import Foundation

public struct ChannelScore: Sendable {
  public let channel: SensorChannel
  public let score: Double
  public let outsideFraction: Double
  public let quantileLoss: Double

  public init(channel: SensorChannel, score: Double, outsideFraction: Double, quantileLoss: Double)
  {
    self.channel = channel
    self.score = score
    self.outsideFraction = outsideFraction
    self.quantileLoss = quantileLoss
  }
}

public enum AnomalyRiskLevel: String, Codable, Sendable {
  case low, medium, high
}

public enum AnomalyDetectorState: Codable, Sendable, Equatable {
  case idle
  case disabled
  case sensorsUnavailable
  case modelUnavailable(String)
  case running
  case paused(String)
}

public struct FusedRisk: Sendable {
  public let windowScore: Double
  public let smoothedScore: Double
  public let level: AnomalyRiskLevel

  public init(windowScore: Double, smoothedScore: Double, level: AnomalyRiskLevel) {
    self.windowScore = windowScore
    self.smoothedScore = smoothedScore
    self.level = level
  }
}

public struct AnomalyAssessment: Sendable {
  public let risk: FusedRisk
  public let channelScores: [ChannelScore]
  public let isCalibrating: Bool

  public init(risk: FusedRisk, channelScores: [ChannelScore], isCalibrating: Bool) {
    self.risk = risk
    self.channelScores = channelScores
    self.isCalibrating = isCalibrating
  }
}

public struct AnomalyRiskSignal: Codable, Sendable {
  public let level: AnomalyRiskLevel
  public let score: Double
  public let modelVersion: String
  public let isCalibrating: Bool
  public let channelCount: Int

  public init(
    level: AnomalyRiskLevel, score: Double, modelVersion: String, isCalibrating: Bool,
    channelCount: Int
  ) {
    self.level = level
    self.score = (score * 100).rounded() / 100
    self.modelVersion = modelVersion
    self.isCalibrating = isCalibrating
    self.channelCount = channelCount
  }
}

public enum AnomalyCheckpoint: String, CaseIterable, Codable, Sendable {
  case login, payment, transfer, other
}

public struct AnomalyCheckpointResult: Sendable {
  public let signal: AnomalyRiskSignal?
  public let shouldStepUp: Bool
  public init(signal: AnomalyRiskSignal?, shouldStepUp: Bool) {
    self.signal = signal
    self.shouldStepUp = shouldStepUp
  }
}
