public enum AnomalyEvent: Sendable {
  case modelLoaded(String, ms: Int)
  case modelLoadFailed(String)
  case sensorsUnavailable
  case inferenceCompleted(ms: Int, channelCount: Int)
  case inferenceFailed(String)
  case riskChanged(from: AnomalyRiskLevel, to: AnomalyRiskLevel, score: Double, shadow: Bool)
  case checkpointAssessed(AnomalyCheckpoint, measured: Bool, shouldStepUp: Bool)
  case stepUpRequested
  case stepUpCompleted(Bool)
  case paused(String)
  case baselineReset
  case modelDownloadStarted(String)
  case modelDownloadCompleted(String, bytes: Int, seconds: Double)
  case modelDownloadFailed(String)
}
public protocol AnomalyEventReporting: Sendable { func report(_ event: AnomalyEvent) }
public struct NoAnomalyEvents: AnomalyEventReporting {
  public init() {}
  public func report(_ event: AnomalyEvent) {}
}

extension AnomalyEvent {
  public var name: String {
    let suffix =
      switch self {
      case .modelLoaded: "model_loaded"
      case .modelLoadFailed: "model_load_failed"
      case .sensorsUnavailable: "sensors_unavailable"
      case .inferenceCompleted: "inference_completed"
      case .inferenceFailed: "inference_failed"
      case .riskChanged: "risk_changed"
      case .checkpointAssessed: "checkpoint_assessed"
      case .stepUpRequested: "step_up_requested"
      case .stepUpCompleted: "step_up_completed"
      case .paused: "paused"
      case .baselineReset: "baseline_reset"
      case .modelDownloadStarted: "model_download_started"
      case .modelDownloadCompleted: "model_download_completed"
      case .modelDownloadFailed: "model_download_failed"
      }
    return "behavioral_anomaly_" + suffix
  }
}
