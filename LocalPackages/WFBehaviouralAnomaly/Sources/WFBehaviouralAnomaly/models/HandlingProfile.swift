import Foundation

public struct HandlingProfile: Codable, Sendable {
  let schemaVersion: Int
  let modelVersion: String
  var samples: [String: [Data]]
  public init(modelVersion: String) {
    schemaVersion = 1
    self.modelVersion = modelVersion
    samples = [:]
  }
  func contexts(_ channel: SensorChannel, limit: Int) -> [[Double]] {
    (samples[channel.rawValue] ?? []).compactMap { data in
      guard !data.isEmpty, data.count % 4 == 0, data.count / 4 <= limit else { return nil }
      let values = data.withUnsafeBytes { bytes in
        stride(from: 0, to: data.count, by: 4).map {
          Double(bytes.loadUnaligned(fromByteOffset: $0, as: Float.self))
        }
      }
      return values.contains(where: \.isFinite) && !values.contains(where: \.isInfinite)
        ? values : nil
    }
  }
  mutating func enroll(_ context: [Double], channel: SensorChannel, cap: Int) {
    let data = context.map(Float.init).withUnsafeBytes { Data($0) }
    samples[channel.rawValue] = Array(((samples[channel.rawValue] ?? []) + [data]).suffix(cap))
  }
}
