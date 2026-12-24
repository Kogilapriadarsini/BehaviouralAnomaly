import Foundation

public struct ChronosModelInput: Sendable {
  public let channel: SensorChannel
  public let normalizedContext: [Float]
  public let mask: [Float]
  public let location: Double
  public let scale: Double

  public init(
    channel: SensorChannel, normalizedContext: [Float], mask: [Float], location: Double,
    scale: Double
  ) {
    self.channel = channel
    self.normalizedContext = normalizedContext
    self.mask = mask
    self.location = location
    self.scale = scale
  }
}

public struct NormalizedSeries: Sendable {
  public let values: [Float]
  public let mask: [Float]
  public let location: Double
  public let scale: Double

  public func denormalize(_ values: [Double]) -> [Double] {
    values.map { $0 * scale + location }
  }
}

public enum ChronosPreprocessor {
  public static func normalize(_ raw: [Double]) -> NormalizedSeries? {
    let finite = raw.filter(\.isFinite)
    guard !finite.isEmpty else { return nil }
    let location = finite.reduce(0, +) / Double(finite.count)
    let variance = finite.reduce(0) { $0 + pow($1 - location, 2) } / Double(finite.count)
    let candidateScale = sqrt(variance)
    let scale = candidateScale.isFinite && candidateScale >= 1e-5 ? candidateScale : 1
    return NormalizedSeries(
      values: raw.map { $0.isFinite ? Float(($0 - location) / scale) : 0 },
      mask: raw.map { $0.isFinite ? 1 : 0 },
      location: location,
      scale: scale
    )
  }

  public static func makeInput(_ raw: [Double], contextLength: Int, channel: SensorChannel)
    -> ChronosModelInput?
  {
    guard contextLength > 0, let normalized = normalize(Array(raw.suffix(contextLength))) else {
      return nil
    }
    let tail = Array(normalized.values.suffix(contextLength))
    let tailMask = Array(normalized.mask.suffix(contextLength))
    let padding = max(0, contextLength - tail.count)
    return ChronosModelInput(
      channel: channel,
      normalizedContext: Array(repeating: 0, count: padding) + tail,
      mask: Array(repeating: 0, count: padding) + tailMask,
      location: normalized.location,
      scale: normalized.scale
    )
  }
}
