import Foundation

public final class AnomalyScoreAggregator {
  public private(set) var smoothedScore = 0.0
  public private(set) var level: AnomalyRiskLevel = .low
  public var thresholds: AnomalyThresholds
  public var alpha: Double
  public var hysteresisMargin: Double
  public var consecutiveWindowsForHigh: Int
  public var cooldownDuration: TimeInterval
  var weights = AnomalyConfiguration().channelWeights
  var maxGapBeforeReset = 60.0
  private var consecutiveHighWindows = 0
  private var cooldownUntil: TimeInterval = 0
  private var lastUpdate: TimeInterval?

  public init(
    thresholds: AnomalyThresholds = .init(), alpha: Double = 0.3, hysteresisMargin: Double = 0.15,
    consecutiveWindowsForHigh: Int = 3, cooldownDuration: TimeInterval = 300
  ) {
    self.thresholds = thresholds
    self.alpha = alpha
    self.hysteresisMargin = hysteresisMargin
    self.consecutiveWindowsForHigh = consecutiveWindowsForHigh
    self.cooldownDuration = cooldownDuration
  }

  /// Checkpoint replay owns its EWMA, but must honor an existing challenge cooldown.
  func checkpointReplay() -> AnomalyScoreAggregator {
    let replay = AnomalyScoreAggregator(
      thresholds: thresholds, alpha: alpha,
      hysteresisMargin: hysteresisMargin, consecutiveWindowsForHigh: consecutiveWindowsForHigh,
      cooldownDuration: cooldownDuration)
    replay.weights = weights
    replay.maxGapBeforeReset = maxGapBeforeReset
    replay.cooldownUntil = cooldownUntil
    return replay
  }

  public func add(_ scores: [ChannelScore], at time: TimeInterval) -> FusedRisk? {
    let present = scores.filter { $0.score.isFinite && $0.score >= 0 && $0.score <= 1 }
    guard !present.isEmpty else { return nil }
    let weight = present.reduce(0) { $0 + (weights[$1.channel] ?? 0) }
    guard weight > 0 else { return nil }
    let window = present.reduce(0) { $0 + $1.score * (weights[$1.channel] ?? 0) } / weight
    if let lastUpdate, time < lastUpdate || time - lastUpdate > maxGapBeforeReset {
      let deadline = cooldownUntil
      reset()
      if time >= lastUpdate { cooldownUntil = deadline }
    }
    smoothedScore = alpha * window + (1 - alpha) * smoothedScore
    lastUpdate = time
    consecutiveHighWindows = window >= thresholds.medium ? consecutiveHighWindows + 1 : 0

    let next: AnomalyRiskLevel
    if time < cooldownUntil {
      next = .low
    } else if smoothedScore >= thresholds.high
      && consecutiveHighWindows >= consecutiveWindowsForHigh
    {
      next = .high
    } else if level == .high && smoothedScore >= thresholds.high - hysteresisMargin {
      next = .high
    } else if smoothedScore >= thresholds.medium
      || (level != .low && smoothedScore >= thresholds.medium - hysteresisMargin)
    {
      next = .medium
    } else {
      next = .low
    }
    level = next
    return FusedRisk(windowScore: window, smoothedScore: smoothedScore, level: next)
  }

  public func stepUpCompleted(success: Bool, at time: TimeInterval) {
    guard success else { return }
    reset()
    cooldownUntil = time + cooldownDuration
  }

  public func reset() {
    cooldownUntil = 0
    smoothedScore = 0
    level = .low
    consecutiveHighWindows = 0
    lastUpdate = nil
  }
}
