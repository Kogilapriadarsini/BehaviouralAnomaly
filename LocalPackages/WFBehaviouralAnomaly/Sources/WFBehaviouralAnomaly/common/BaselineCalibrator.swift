import Foundation

public final class BaselineCalibrator {
  public private(set) var baseline: UserBaseline
  private let config: AnomalyConfiguration
  public let minimumSessions: Int
  public let minimumWindows: Int
  public let defaultThresholds: AnomalyThresholds

  public var isCalibrating: Bool {
    baseline.sessionCount < minimumSessions || baseline.windowScores.count < minimumWindows
  }

  public var thresholds: AnomalyThresholds {
    guard !isCalibrating else { return defaultThresholds }
    let sorted = baseline.windowScores.sorted()
    let medium = max(0.3, percentile(sorted, config.baselineMediumPercentile))
    let high = max(0.45, percentile(sorted, config.baselineHighPercentile))
    return AnomalyThresholds(medium: medium, high: high)
  }

  public init(
    configuration: AnomalyConfiguration = .init(), baseline: UserBaseline? = nil,
    modelVersion: String = "chronos-3-mini-coreml"
  ) {
    var configuration = configuration
    configuration.sanitize()
    config = configuration
    let compatible = baseline?.schemaVersion == 1 && baseline?.modelVersion == modelVersion
    if compatible, let stored = baseline {
      self.baseline = UserBaseline(
        modelVersion: modelVersion, sessionCount: min(Int.max - 1, max(0, stored.sessionCount)),
        windowScores: Array(stored.windowScores.suffix(configuration.maxStoredBaselineScores)))
    } else {
      self.baseline = UserBaseline(modelVersion: modelVersion)
    }
    minimumSessions = configuration.minimumBaselineSessions
    minimumWindows = configuration.minimumBaselineWindows
    defaultThresholds = configuration.thresholds
  }

  public func beginSession() {
    if baseline.sessionCount < Int.max { baseline.sessionCount += 1 }
  }

  public func record(windowScore: Double, level: AnomalyRiskLevel) {
    guard level == .low, windowScore.isFinite, (0...1).contains(windowScore) else { return }
    baseline.windowScores.append(windowScore)
    if baseline.windowScores.count > config.maxStoredBaselineScores {
      baseline.windowScores.removeFirst(
        baseline.windowScores.count - config.maxStoredBaselineScores)
    }
  }

  private func percentile(_ values: [Double], _ p: Double) -> Double {
    guard !values.isEmpty else { return 0 }
    let index = min(max(Int(ceil(Double(values.count) * p)) - 1, 0), values.count - 1)
    return values[index]
  }
}
