import Combine
import Foundation

@MainActor public final class BehavioralAnomalyViewModel: ObservableObject {
  @Published public private(set) var state: AnomalyDetectorState = .idle
  @Published public private(set) var assessment: AnomalyAssessment?
  public let engine: BehavioralAnomalyEngine
  public init(context: AnomalyContext? = nil) {
    engine = BehavioralAnomalyEngine(context: context)
    engine.onUpdate = { [weak self] state, result in
      self?.state = state
      self?.assessment = result
    }
  }
  public func start(userKey: String) { engine.start(userKey: userKey) }
  public func assessNow(for checkpoint: AnomalyCheckpoint) async -> AnomalyCheckpointResult {
    await engine.assessNow(for: checkpoint)
  }
  public func stop() { engine.stop() }
  public func stepUpCompleted(success: Bool) { engine.stepUpCompleted(success: success) }
  public var riskSignal: AnomalyRiskSignal? { engine.currentSignal() }
}
