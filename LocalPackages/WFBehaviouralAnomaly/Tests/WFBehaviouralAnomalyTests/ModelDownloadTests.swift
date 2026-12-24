import XCTest

@testable import WFBehaviouralAnomaly

private actor MockHTTP: ModelHTTPClient {
  var count = 0
  let manifest: Data
  init(_ manifest: Data) { self.manifest = manifest }
  func fetch(_ url: URL, to file: URL, limit: Int) async throws {
    count += 1
    try (url.lastPathComponent == "manifest.json" ? manifest : Data([1, 2])).write(to: file)
  }
}
final class ModelDownloadTests: XCTestCase {
  let url = URL(string: "https://models.example.org/manifest.json")!
  func source(_ pin: String) -> ChronosModelSource {
    ChronosModelSource(manifestURL: url, allowedHosts: ["models.example.org"], manifestSHA256: pin)
  }
  func manifest(_ path: String = "a.mlmodel") -> Data {
    Data(
      """
      {"schemaVersion":1,"modelName":"chronos-3-mini","version":"1","format":"mlmodel","files":[{"path":"\(path)","size":2,"sha256":"\(Data([1,2]).digest)"}]}
      """.utf8)
  }
  func testHost() {
    let s = source("bad")
    XCTAssertTrue(s.isAllowed(url))
    for value in [
      "http://models.example.org", "https://models.example.org:444",
      "https://user@models.example.org", "https://models.example.org.attacker.example",
    ] { XCTAssertFalse(s.isAllowed(URL(string: value)!)) }
  }
  func testPaths() throws {
    for name in ["../model", "/model", "a//b", "a/%2E%2E/x", "."] {
      let model = try JSONDecoder().decode(ChronosModelManifest.self, from: manifest(name))
      XCTAssertThrowsError(try model.validate(expected: "chronos-3-mini"))
    }
  }
  func testInstallAndTampering() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let data = manifest()
    let mock = MockHTTP(data)
    let downloader = ChronosModelDownloader(
      source: source(data.digest), root: root, client: mock, compile: { _, _ in FixtureModel() })
    async let a = downloader.ensureInstalled()
    async let b = downloader.ensureInstalled()
    _ = try await (a, b)
    let count = await mock.count
    XCTAssertEqual(count, 2)
    let cached = await downloader.existing()
    XCTAssertNotNil(cached)
    try Data([3, 4]).write(to: root.appendingPathComponent(data.digest + "/model.mlmodel"))
    let tampered = await downloader.existing()
    XCTAssertNil(tampered)
  }
  func testPin() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let downloader = ChronosModelDownloader(
      source: source(Data().digest), root: root, client: MockHTTP(manifest()))
    do {
      _ = try await downloader.ensureInstalled()
      XCTFail()
    } catch ModelDownloadError.pinMismatch {}
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
  }
}
