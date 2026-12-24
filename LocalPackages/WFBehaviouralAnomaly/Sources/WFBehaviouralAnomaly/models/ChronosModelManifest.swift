import Foundation

enum ModelDownloadError: String, Error {
  case invalidManifest, unsafePath, invalidHost, pinMismatch, sizeMismatch, hashMismatch,
    invalidResponse, noSpace, downloading
}
public struct ChronosModelSource: Sendable {
  let manifestURL: URL
  let hosts: Set<String>
  let pin: String
  let name: String
  public init(
    manifestURL: URL, allowedHosts: Set<String>, manifestSHA256: String,
    modelName: String = "chronos-3-mini"
  ) {
    self.manifestURL = manifestURL
    hosts = Set(allowedHosts.map { $0.lowercased() })
    pin = manifestSHA256.lowercased()
    name = modelName
  }
  func isAllowed(_ url: URL) -> Bool {
    url.scheme?.lowercased() == "https" && url.user == nil && url.password == nil
      && (url.port ?? 443) == 443 && hosts.contains(url.host?.lowercased() ?? "")
  }
}
struct ChronosModelManifest: Decodable {
  struct File: Decodable {
    let path: String
    let size: Int
    let sha256: String
  }
  struct IO: Decodable {
    let inputName, outputName, maskName: String?
    let contextLength, predictionLength: Int?
    let quantileLevels: [Double]?
  }
  let schemaVersion: Int
  let modelName, version, format: String
  let files: [File]
  let io: IO?
  var descriptor: ChronosModelDescriptor {
    let d = ChronosModelDescriptor.chronos3Mini
    var result = ChronosModelDescriptor(
      modelName: modelName, resourceName: modelName,
      contextLength: io?.contextLength ?? d.contextLength,
      predictionLength: io?.predictionLength ?? d.predictionLength,
      quantileLevels: io?.quantileLevels ?? d.quantileLevels,
      inputName: io?.inputName ?? d.inputName, outputName: io?.outputName ?? d.outputName)
    result.maskName = io?.maskName
    return result
  }
  static func safe(_ token: String) -> Bool {
    !token.isEmpty && token != "." && token != ".." && token.utf8.count <= 64
      && token.utf8.allSatisfy {
        (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
          || [45, 46, 95].contains($0)
      }
  }
  func validate(expected: String) throws -> Int {
    guard schemaVersion == 1, modelName == expected, Self.safe(modelName), Self.safe(version),
      (1...64).contains(files.count),
      format == "mlpackage" || (format == "mlmodel" && files.count == 1)
    else { throw ModelDownloadError.invalidManifest }
    var seen = Set<String>()
    var total = 0
    for file in files {
      let parts = file.path.components(separatedBy: "/")
      guard file.path.count <= 256, parts.count <= 8, parts.allSatisfy(Self.safe),
        seen.insert(file.path.lowercased()).inserted
      else { throw ModelDownloadError.unsafePath }
      guard file.size > 0, file.size <= 600_000_000 - total, file.sha256.count == 64,
        file.sha256.allSatisfy(\.isHexDigit)
      else { throw ModelDownloadError.invalidManifest }
      total += file.size
    }
    return total
  }
}
