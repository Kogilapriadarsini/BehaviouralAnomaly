import Foundation

public struct AnomalyThresholds: Codable, Sendable, Equatable {
  public var medium: Double
  public var high: Double

  public init(medium: Double = 0.4, high: Double = 0.6) {
    self.medium = medium
    self.high = high
    sanitize()
  }

  public mutating func sanitize() {
    medium = medium.isFinite ? min(max(medium, 0.05), 0.9) : 0.4
    high = high.isFinite ? min(max(high, 0.1), 0.95) : 0.6
    high = max(high, medium + 0.05)
    if high > 0.95 {
      high = 0.95
      medium = min(medium, 0.9)
    }
  }
}

public enum AnomalyInferenceMode: String, Codable, Sendable {
  case hybrid, continuous
}

public struct AnomalyConfiguration: Codable, Sendable {
  public var contextLength = 512
  public var predictionLength = 16
  public var minInterTapInterval = 0.03
  public var maxInterTapInterval = 3.0
  public var stalenessLimit = 2.0
  public var touchStalenessLimit = 30.0
  public var anchorRefreshScore = 0.2
  public var minimumObservedFraction = 0.75
  public var maxGapBeforeReset = 60.0
  public var maxStoredBaselineScores = 500
  public var maxProfileSamplesPerChannel = 3
  public var minimumProfileSamples = 2
  public var minimumProfileSessionWindows = 6
  public var channelWeights = Dictionary(
    uniqueKeysWithValues: SensorChannel.allCases.map { ($0, $0.defaultWeight) })
  public var motionSampleRate = 25.0
  public var maxMotionGap = 0.5
  public var touchBufferCapacity = 256
  public var minimumMotionPoints = 128
  public var minimumTouchPoints = 24
  public var motionObservedHorizon = 50
  public var touchObservedHorizon = 8
  public var lowerQuantile = 0.1
  public var upperQuantile = 0.9
  public var minimumBandHalfWidth = 0.25
  public var outsideFractionWeight = 0.7
  public var quantileLossCap = 1.0
  public var ewmaAlpha = 0.3
  public var hysteresisMargin = 0.15
  public var consecutiveWindowsForHigh = 3
  public var cooldownDuration = 300.0
  public var inferenceMode: AnomalyInferenceMode = .hybrid
  public var backgroundInferenceInterval = 30.0
  public var backgroundSliceSpacing = 10.0
  public var checkpointLookback = 60.0
  public var checkpointSliceSpacing = 5.0

  func interval(lowPower: Bool) -> Double {
    if inferenceMode == .hybrid { return backgroundInferenceInterval }
    return lowPower ? lowPowerInferenceInterval : inferenceInterval
  }

  public var inferenceInterval = 5.0
  public var lowPowerInferenceInterval = 15.0
  public var minimumBaselineSessions = 5
  public var minimumBaselineWindows = 60
  public var baselineMediumPercentile = 0.95
  public var baselineHighPercentile = 0.99
  public var thresholds = AnomalyThresholds()

  public init() {}

  public mutating func sanitize() {
    motionSampleRate = motionSampleRate.isFinite ? min(max(motionSampleRate, 5), 100) : 25
    maxMotionGap = max(maxMotionGap.isFinite ? maxMotionGap : 0.5, 0)
    predictionLength = min(4096, max(1, predictionLength))
    contextLength = min(65536, max(1, contextLength))
    minimumBaselineSessions = max(1, minimumBaselineSessions)
    maxStoredBaselineScores = min(500, max(1, maxStoredBaselineScores))
    minimumBaselineWindows = min(maxStoredBaselineScores, max(1, minimumBaselineWindows))
    maxProfileSamplesPerChannel = min(5, max(1, maxProfileSamplesPerChannel))
    minimumProfileSamples = min(maxProfileSamplesPerChannel, max(1, minimumProfileSamples))
    minimumProfileSessionWindows = max(1, minimumProfileSessionWindows)
    channelWeights = channelWeights.filter { $0.value.isFinite && $0.value > 0 }
    func unit(_ v: Double, _ fallback: Double) -> Double {
      v.isFinite ? min(1, max(0, v)) : fallback
    }
    anchorRefreshScore = unit(anchorRefreshScore, 0.2)
    minimumObservedFraction = max(0.01, unit(minimumObservedFraction, 0.75))
    baselineMediumPercentile = unit(baselineMediumPercentile, 0.95)
    baselineHighPercentile = max(baselineMediumPercentile, unit(baselineHighPercentile, 0.99))
    if lowerQuantile >= upperQuantile {
      lowerQuantile = 0.1
      upperQuantile = 0.9
    }
    if !cooldownDuration.isFinite || cooldownDuration < 0 { cooldownDuration = 300 }
    if !maxGapBeforeReset.isFinite || maxGapBeforeReset <= 0 { maxGapBeforeReset = 60 }
    if !stalenessLimit.isFinite || stalenessLimit <= 0 { stalenessLimit = 2 }
    if !touchStalenessLimit.isFinite || touchStalenessLimit <= 0 { touchStalenessLimit = 30 }
    if !minInterTapInterval.isFinite || minInterTapInterval < 0 { minInterTapInterval = 0.03 }
    if !maxInterTapInterval.isFinite || maxInterTapInterval <= minInterTapInterval {
      maxInterTapInterval = minInterTapInterval + 3
    }
    motionObservedHorizon = min(max(motionObservedHorizon, 1), predictionLength)
    touchObservedHorizon = min(max(touchObservedHorizon, 1), predictionLength)
    minimumMotionPoints = max(
      minimumMotionPoints, max(16, min(predictionLength, motionObservedHorizon) + 16))
    minimumTouchPoints = max(
      minimumTouchPoints, max(8, min(predictionLength, touchObservedHorizon) + 8))
    touchBufferCapacity = min(65536, max(touchBufferCapacity, minimumTouchPoints))
    lowerQuantile = lowerQuantile.isFinite ? min(max(lowerQuantile, 0.001), 0.499) : 0.1
    upperQuantile =
      upperQuantile.isFinite ? min(max(upperQuantile, lowerQuantile + 0.001), 0.999) : 0.9
    if lowerQuantile >= upperQuantile {
      lowerQuantile = 0.1
      upperQuantile = 0.9
    }
    minimumBandHalfWidth = max(minimumBandHalfWidth.isFinite ? minimumBandHalfWidth : 0.25, 0)
    outsideFractionWeight = min(
      max(outsideFractionWeight.isFinite ? outsideFractionWeight : 0.7, 0), 1)
    quantileLossCap = max(quantileLossCap.isFinite ? quantileLossCap : 1, 0.0001)
    ewmaAlpha = min(max(ewmaAlpha.isFinite ? ewmaAlpha : 0.3, 0.01), 1)
    hysteresisMargin = min(max(hysteresisMargin.isFinite ? hysteresisMargin : 0.15, 0), 1)
    consecutiveWindowsForHigh = max(consecutiveWindowsForHigh, 1)
    func bounded(_ value: Double, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
      value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : fallback
    }
    backgroundInferenceInterval = bounded(backgroundInferenceInterval, 30, 5...120)
    backgroundSliceSpacing = bounded(backgroundSliceSpacing, 10, 5...backgroundInferenceInterval)
    checkpointLookback = bounded(checkpointLookback, 60, 5...120)
    checkpointSliceSpacing = bounded(checkpointSliceSpacing, 5, 5...checkpointLookback)
    inferenceInterval = max(inferenceInterval.isFinite ? inferenceInterval : 5, 1)
    lowPowerInferenceInterval = max(
      lowPowerInferenceInterval.isFinite ? lowPowerInferenceInterval : 15, inferenceInterval)
    thresholds.sanitize()
  }
}
