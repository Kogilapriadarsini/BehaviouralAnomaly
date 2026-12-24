import Foundation

public struct QuantileForecast: Sendable {
  public let levels: [Double]
  /// Values are indexed `[quantile][horizon]`.
  public let values: [[Double]]

  public init(levels: [Double], values: [[Double]]) {
    self.levels = levels
    self.values = values
  }
}
