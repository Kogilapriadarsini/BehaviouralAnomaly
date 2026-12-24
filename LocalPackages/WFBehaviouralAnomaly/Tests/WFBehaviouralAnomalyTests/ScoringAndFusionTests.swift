import XCTest

@testable import WFBehaviouralAnomaly

final class ScoringAndFusionTests: XCTestCase {
  func testMiss() {
    let forecast = QuantileForecast(
      levels: [0.1, 0.5, 0.9], values: Array(repeating: [0, 0, 0, 0, 0], count: 3))
    let score = AnomalyScorer.score(channel: .pitch, forecast: forecast, actual: [0, 0, 0, 0, 1])
    XCTAssertEqual(score!.outsideFraction, 0.2)
    XCTAssertEqual(score!.score, 0.03, accuracy: 1e-6)
    XCTAssertNil(
      AnomalyScorer.score(channel: .pitch, forecast: forecast, actual: [.nan, .nan, 1, 2, 3]))
  }
  func testCooldown() {
    let fusion = AnomalyScoreAggregator(alpha: 1)
    func level(_ t: Double, _ value: Double = 1) -> AnomalyRiskLevel? {
      fusion.add([.init(channel: .roll, score: value, outsideFraction: 0, quantileLoss: 0)], at: t)?
        .level
    }
    XCTAssertEqual(level(1), .medium)
    XCTAssertEqual(level(2), .medium)
    XCTAssertEqual(level(3), .high)
    fusion.stepUpCompleted(success: false, at: 4)
    XCTAssertEqual(level(5, 0.5), .high)
    fusion.stepUpCompleted(success: true, at: 6)
    XCTAssertEqual(level(7), .low)
    XCTAssertEqual(level(8), .low)
  }
  func testVersion() {
    let old = UserBaseline(
      modelVersion: "old", sessionCount: 5, windowScores: Array(repeating: 0.1, count: 60))
    XCTAssertTrue(BaselineCalibrator(baseline: old, modelVersion: "new").isCalibrating)
    let c = BaselineCalibrator(baseline: old, modelVersion: "old")
    XCTAssertEqual(c.thresholds, .init(medium: 0.3, high: 0.45))
    c.record(windowScore: 1, level: .high)
    XCTAssertEqual(c.baseline.windowScores.count, 60)
  }
}
extension ScoringAndFusionTests {
  func testCooldownSurvivesGap() {
    let fusion = AnomalyScoreAggregator(alpha: 1, consecutiveWindowsForHigh: 1)
    fusion.stepUpCompleted(success: true, at: 0)
    let score = ChannelScore(channel: .roll, score: 1, outsideFraction: 1, quantileLoss: 1)
    for t in [1.0, 80.0, 299.0] { XCTAssertEqual(fusion.add([score], at: t)?.level, .low) }
    XCTAssertEqual(fusion.add([score], at: 301)?.level, .high)
  }
}
