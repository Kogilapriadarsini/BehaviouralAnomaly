public protocol AnomalyFeatureFlagProviding {
  var isEnabled: Bool { get }
  var shadowMode: Bool { get }
  var isCrossSessionProfileEnabled: Bool { get }
  var thresholdOverride: AnomalyThresholds? { get }
}
public struct StaticAnomalyFeatureFlags: AnomalyFeatureFlagProviding {
  public var isEnabled = true
  public var shadowMode = true
  /// Qualifying sessions retain handling samples in the configured per-user store.
  public var isCrossSessionProfileEnabled = true
  public var thresholdOverride: AnomalyThresholds?
  public init() {}
}
@MainActor public protocol AnomalyRiskResponding: AnyObject {
  func requestStepUp(for signal: AnomalyRiskSignal)
}
