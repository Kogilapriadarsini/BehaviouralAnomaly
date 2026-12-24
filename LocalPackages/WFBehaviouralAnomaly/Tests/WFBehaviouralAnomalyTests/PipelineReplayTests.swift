import XCTest

@testable import WFBehaviouralAnomaly

final class PipelineReplayTests: XCTestCase {
  @MainActor func testBackgroundHandover() async throws {
    let p = AnomalyPipeline(forecaster: FixtureModel(), configuration: configuration())
    let normal = try await feed(p, 0)
    XCTAssertEqual(normal?.risk.level, .low)
    let repeated = try await p.evaluate(at: 1.5)
    XCTAssertNil(repeated)
    p.clearBuffers()
    var result: AnomalyAssessment?
    for i in 1...3 { result = try await feed(p, i * 40, 10) }
    XCTAssertEqual(result?.risk.level, .high)
    p.stepUpCompleted(success: true, at: 7)
    let next = try await feed(p, 200, 10)
    XCTAssertEqual(next?.risk.level, .low)
    XCTAssertLessThan(next!.risk.windowScore, 0.01)
  }
  @MainActor func testProfileEnrollment() async throws {
    var profile = HandlingProfile(modelVersion: "test")
    for i in 1...2 {
      let p = AnomalyPipeline(
        forecaster: FixtureModel(), configuration: configuration(), profile: profile)
      _ = try await feed(p, 0)
      profile = try XCTUnwrap(p.profileForSaving())
      XCTAssertEqual(p.profileForSaving()?.samples["pitch"]?.count, i)
    }
    let p = AnomalyPipeline(
      forecaster: FixtureModel(), configuration: configuration(), profile: profile)
    let result = try await feed(p, 0, 10)
    XCTAssertEqual(result?.risk.level, .medium)
    XCTAssertEqual(p.profileForSaving()?.samples, profile.samples)
  }
  @MainActor func testMotionGateAndStaleness() async throws {
    let p = AnomalyPipeline(forecaster: FixtureModel(), configuration: configuration())
    let recording = try JSONDecoder().decode(
      SensorRecording.self,
      from: Data(
        contentsOf: Bundle.module.url(forResource: "genuine_session", withExtension: "json")!))
    XCTAssertEqual(recording.motion.count, 36)
    for r in recording.motion { p.ingest(r) }
    var conditions = DeviceConditions()
    conditions.isUserInMotion = true
    let gated = try await p.evaluate(at: 1.5, conditions: conditions)
    XCTAssertNil(gated)
    let stale = try await p.evaluate(at: 4)
    XCTAssertNil(stale)
  }
  @MainActor func testTouchOnly() async throws {
    let p = AnomalyPipeline(forecaster: FixtureModel(), configuration: configuration())
    for i in 0...24 { p.ingest(.tap(timestamp: Double(i) / 2)) }
    var conditions = DeviceConditions()
    conditions.isAssistiveInputActive = true
    let gated = try await p.evaluate(at: 12, conditions: conditions)
    XCTAssertNil(gated)
    let result = try await p.evaluate(at: 12)
    XCTAssertEqual(result?.channelScores.first?.channel, .interTapInterval)
  }
  #if DEBUG
    @MainActor func testRealReplays() async throws {
      let normal = try await DebugSensorReplay.run(takeover: false)
      let changed = try await DebugSensorReplay.run(takeover: true)
      XCTAssertEqual(normal.channelScores.count, 6)
      XCTAssertEqual(normal.risk.level, .low)
      XCTAssertGreaterThan(changed.risk.smoothedScore, normal.risk.smoothedScore)
      XCTAssertEqual(changed.risk.level, .high)
    }
  #endif
}
