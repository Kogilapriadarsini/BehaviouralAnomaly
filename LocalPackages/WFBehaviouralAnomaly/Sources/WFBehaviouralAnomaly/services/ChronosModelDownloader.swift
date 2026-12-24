import CoreML
import CryptoKit
import Foundation

extension Data {
  var digest: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}
protocol ModelHTTPClient: Sendable {
  func fetch(_ url: URL, to file: URL, limit: Int) async throws
}
final class URLSessionModelHTTPClient: NSObject, URLSessionTaskDelegate, ModelHTTPClient {
  let source: ChronosModelSource
  init(_ source: ChronosModelSource) { self.source = source }
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(request.url.map(source.isAllowed) == true ? request : nil)
  }
  func fetch(_ url: URL, to file: URL, limit: Int) async throws {
    guard source.isAllowed(url) else { throw ModelDownloadError.invalidHost }
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.urlCache = nil
    config.tlsMinimumSupportedProtocolVersion = .TLSv12
    config.allowsCellularAccess = false
    config.allowsExpensiveNetworkAccess = false
    config.allowsConstrainedNetworkAccess = false
    let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let (bytes, response) = try await session.bytes(from: url)
    guard (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength <= limit
    else { throw ModelDownloadError.invalidResponse }
    try Data().write(to: file, options: .withoutOverwriting)
    let handle = try FileHandle(forWritingTo: file)
    defer { try? handle.close() }
    var count = 0
    var chunk = Data()
    for try await byte in bytes {
      guard count < limit else { throw ModelDownloadError.sizeMismatch }
      chunk.append(byte)
      count += 1
      if chunk.count == 1_048_576 {
        try handle.write(contentsOf: chunk)
        chunk.removeAll(keepingCapacity: true)
      }
    }
    try handle.write(contentsOf: chunk)
  }
}
actor ChronosModelDownloader {
  typealias Compile = @Sendable (URL, ChronosModelManifest) throws -> any TimeSeriesForecasting
  let source: ChronosModelSource
  let client: any ModelHTTPClient
  let root: URL
  let compile: Compile
  private let fm = FileManager.default
  private var pending: Task<any TimeSeriesForecasting, Error>?
  init(
    source: ChronosModelSource, root: URL? = nil, client: (any ModelHTTPClient)? = nil,
    compile: @escaping Compile = { url, manifest in
      try ChronosCoreMLForecaster(
        descriptor: manifest.descriptor, compiledURL: MLModel.compileModel(at: url),
        version: manifest.version)
    }
  ) {
    self.source = source
    self.client = client ?? URLSessionModelHTTPClient(source)
    self.compile = compile
    self.root =
      root
      ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("BehavioralAnomaly/DownloadedModels")
  }
  private var installed: URL { root.appendingPathComponent(source.pin) }
  private func manifest(_ dir: URL) throws -> ChronosModelManifest {
    let data = try Data(
      contentsOf: dir.appendingPathComponent("manifest.json"), options: .mappedIfSafe)
    guard data.count <= 262144, data.digest == source.pin else {
      throw ModelDownloadError.pinMismatch
    }
    let m = try JSONDecoder().decode(ChronosModelManifest.self, from: data)
    _ = try m.validate(expected: source.name)
    return m
  }
  private func fileURL(_ dir: URL, _ m: ChronosModelManifest, _ file: ChronosModelManifest.File)
    -> URL
  {
    let base = dir.appendingPathComponent("model." + m.format)
    return m.format == "mlmodel" ? base : base.appendingPathComponent(file.path)
  }
  private func verify(_ dir: URL, _ m: ChronosModelManifest) throws -> any TimeSeriesForecasting {
    let base = dir.appendingPathComponent("model." + m.format)
    var expected = Set<String>()
    for file in m.files {
      let url = fileURL(dir, m, file)
      guard
        url.resolvingSymlinksInPath().path == url.standardizedFileURL.path
          || url.resolvingSymlinksInPath().path
            == fileURL(dir.resolvingSymlinksInPath(), m, file).path,
        try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]).fileSize == file.size
      else { throw ModelDownloadError.sizeMismatch }
      expected.insert(url.standardizedFileURL.path)
      let handle = try FileHandle(forReadingFrom: url)
      defer { try? handle.close() }
      var hash = SHA256()
      while let part = try handle.read(upToCount: 1_048_576), !part.isEmpty {
        hash.update(data: part)
      }
      guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == file.sha256.lowercased()
      else { throw ModelDownloadError.hashMismatch }
    }
    if m.format == "mlpackage" {
      guard
        let enumerator = fm.enumerator(
          at: base, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      else { throw ModelDownloadError.invalidManifest }
      for case let url as URL in enumerator {
        let attrs = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard attrs.isSymbolicLink != true,
          attrs.isDirectory == true || expected.contains(url.standardizedFileURL.path)
        else { throw ModelDownloadError.unsafePath }
      }
    }
    return try compile(base, m)
  }
  func existing() -> (any TimeSeriesForecasting)? {
    guard source.pin.count == 64, source.pin.allSatisfy(\.isHexDigit),
      fm.fileExists(atPath: installed.path)
    else { return nil }
    do { return try verify(installed, manifest(installed)) } catch {
      try? fm.removeItem(at: installed)
      return nil
    }
  }
  func ensureInstalled() async throws -> any TimeSeriesForecasting {
    if let pending { return try await pending.value }
    if let existing = existing() { return existing }
    let task = Task { try await download() }
    pending = task
    defer { pending = nil }
    return try await task.value
  }
  private func download() async throws -> any TimeSeriesForecasting {
    guard source.isAllowed(source.manifestURL), source.pin.count == 64,
      source.pin.allSatisfy(\.isHexDigit)
    else { throw ModelDownloadError.invalidHost }
    var directory = root
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    var flags = URLResourceValues()
    flags.isExcludedFromBackup = true
    try directory.setResourceValues(flags)
    let stage = root.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: stage, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: stage) }
    try await client.fetch(
      source.manifestURL, to: stage.appendingPathComponent("manifest.json"), limit: 262144)
    let m = try manifest(stage)
    let size = try m.validate(expected: source.name)
    if let free = try root.resourceValues(forKeys: [.volumeAvailableCapacityKey])
      .volumeAvailableCapacity, free < 2 * size + 50_000_000
    {
      throw ModelDownloadError.noSpace
    }
    for file in m.files {
      let url = fileURL(stage, m, file)
      try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      let remote = source.manifestURL.deletingLastPathComponent().appendingPathComponent(file.path)
      guard source.isAllowed(remote) else { throw ModelDownloadError.invalidHost }
      try await client.fetch(remote, to: url, limit: file.size)
    }
    let model = try verify(stage, m)
    try fm.moveItem(at: stage, to: installed)
    return model
  }
  func installedSize() -> Int { (try? manifest(installed).files.reduce(0) { $0 + $1.size }) ?? 0 }
}
