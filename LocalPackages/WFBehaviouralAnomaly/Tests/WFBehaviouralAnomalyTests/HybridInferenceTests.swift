import XCTest

@testable import WFBehaviouralAnomaly

private actor BatchRecorder: TimeSeriesForecasting {
  let contextLength = 32, predictionLength = 4, modelVersion = "test"
  private(set) var batches = [[ChronosModelInput]]()
  var failing = false
  func fail() { failing = true }
  func forecast(_ inputs: [ChronosModelInput]) async throws -> [QuantileForecast] {
    batches.append(inputs)
    if failing { throw ForecastingError.invalidOutput }
    return try await FixtureModel().forecast(inputs)
  }
}

@MainActor private final class ChallengeSpy: AnomalyRiskResponding {
  var calls = 0
  func requestStepUp(for signal: AnomalyRiskSignal) { calls += 1 }
}

final class HybridInferenceTests: XCTestCase {
  func testCadenceAndBounds() {
    var c = AnomalyConfiguration()
    XCTAssertEqual(c.inferenceMode, .hybrid)
    XCTAssertEqual(c.interval(lowPower: false), 30)
    XCTAssertEqual(c.interval(lowPower: true), 30)
    XCTAssertEqual(c.backgroundSliceSpacing, 10)
    XCTAssertEqual(c.checkpointLookback, 60)
    XCTAssertEqual(c.checkpointSliceSpacing, 5)
    c.inferenceMode = .continuous
    XCTAssertEqual(c.interval(lowPower: false), 5)
    XCTAssertEqual(c.interval(lowPower: true), 15)
    c.checkpointLookback = .infinity
    c.checkpointSliceSpacing = 0
    c.backgroundInferenceInterval = 200
    c.backgroundSliceSpacing = .nan
    c.sanitize()
    XCTAssertEqual(c.checkpointLookback, 60)
    XCTAssertEqual(c.checkpointSliceSpacing, 5)
    XCTAssertEqual(c.backgroundInferenceInterval, 120)
    XCTAssertEqual(c.backgroundSliceSpacing, 10)
  }
  @MainActor func testScheduledBatchAndNoDoubleCounting() async throws {
    let model = BatchRecorder()
    let p = AnomalyPipeline(forecaster: model, configuration: configuration())
    for i in 0...750 { p.ingest(reading(i)) }
    _ = try await p.evaluate(at: 30, lookback: 30, spacing: 10)
    let repeated = try await p.evaluate(at: 30, lookback: 30, spacing: 10)
    XCTAssertNil(repeated)
    let batches = await model.batches
    XCTAssertEqual(batches.count, 1)
    XCTAssertEqual(p.calibrator.baseline.windowScores.count, 3)
  }
  @MainActor func testCheckpointHistoryAndIsolation() async throws {
    let model = BatchRecorder()
    let p = AnomalyPipeline(forecaster: model, configuration: configuration())
    for i in 0...1750 { p.ingest(reading(i, Double(i))) }
    for _ in 0..<2 {
      _ = try await p.evaluate(at: 70, lookback: 60, spacing: 5, checkpoint: true)
    }
    let batches = await model.batches
    XCTAssertEqual(batches.count, 2)
    let pitch = batches[0].filter { $0.channel == .pitch }.map(\.location)
    // Twelve chronological slices plus one shared anchor. No future context.
    XCTAssertEqual(pitch.count, 13)
    XCTAssertEqual(pitch.first, 375 - 19.5)
    XCTAssertEqual(pitch.last, 1750 - 19.5)
    XCTAssertTrue(p.calibrator.baseline.windowScores.isEmpty)
    let scheduled = try await p.evaluate(at: 70)
    XCTAssertNotNil(scheduled)
  }
  @MainActor func testCheckpointDecisionAndFallback() async throws {
    let sensors = TestSensors()
    let flags = Flags()
    let model = BatchRecorder()
    let spy = ChallengeSpy()
    var now = 0.0
    var context = AnomalyContext(
      configuration: configuration(), motionSource: sensors, touchSource: sensors,
      deviceConditions: sensors, baselineStore: InMemoryBaselineStore(),
      profileStore: InMemoryHandlingProfileStore(), featureFlags: flags, makeForecaster: { model })
    context.clock = { now }
    let engine = BehavioralAnomalyEngine(context: context)
    engine.responder = spy
    let idle = await engine.assessNow(for: .login)
    XCTAssertNil(idle.signal)
    XCTAssertFalse(idle.shouldStepUp)
    engine.start(userKey: "test")
    defer { engine.stop() }
    for _ in 0..<100 where engine.state != .running { await Task.yield() }
    let callback = try XCTUnwrap(sensors.callback)
    for i in 0...1500 { callback(reading(i, i > 750 ? 10 : 0)) }
    now = 60
    let shadow = await engine.assessNow(for: .payment)
    XCTAssertEqual(shadow.signal?.level, .high)
    XCTAssertFalse(shadow.shouldStepUp)
    flags.shadowMode = false
    let transfer = await engine.assessNow(for: .transfer)
    XCTAssertTrue(transfer.shouldStepUp)
    XCTAssertEqual(spy.calls, 0)
    XCTAssertNil(engine.currentSignal())
    flags.shadowMode = true
    await engine.tick()
    XCTAssertEqual(engine.currentSignal()?.level, .high)
    flags.shadowMode = false
    await model.fail()
    let error = await engine.assessNow(for: .other)
    XCTAssertEqual(error.signal?.level, .high)
    XCTAssertFalse(error.shouldStepUp)
    sensors.current.thermal = true
    let hot = await engine.assessNow(for: .payment)
    XCTAssertFalse(hot.shouldStepUp)
    flags.isEnabled = false
    let disabled = await engine.assessNow(for: .payment)
    XCTAssertFalse(disabled.shouldStepUp)
    XCTAssertNil(disabled.signal)
    XCTAssertEqual(spy.calls, 0)
  }
  @MainActor func testTouchHistoryAndStaleData() async throws {
    let model = BatchRecorder()
    let p = AnomalyPipeline(forecaster: model, configuration: configuration())
    for i in 0...600 { p.ingest(.swipe(timestamp: Double(i) / 10, velocity: 200)) }
    let result = try await p.evaluate(at: 60, lookback: 60, spacing: 5, checkpoint: true)
    XCTAssertEqual(result?.channelScores.map(\.channel), [.swipeVelocity])
    let stale = try await p.evaluate(at: 91, lookback: 60, spacing: 5, checkpoint: true)
    XCTAssertNil(stale)
    let batches = await model.batches
    XCTAssertEqual(batches.map(\.count), [12])
  }
  @MainActor func testCheckpointCooldown() async throws {
    let p = AnomalyPipeline(forecaster: FixtureModel(), configuration: configuration())
    p.stepUpCompleted(success: true, at: 0)
    for i in 0...1500 { p.ingest(reading(i, i > 750 ? 10 : 0)) }
    let result = try await p.evaluate(at: 60, lookback: 60, spacing: 5, checkpoint: true)
    XCTAssertEqual(result?.risk.level, .low)
  }
  func testAnalyticsName() {
    XCTAssertEqual(
      AnomalyEvent.checkpointAssessed(.payment, measured: true, shouldStepUp: false).name,
      "behavioral_anomaly_checkpoint_assessed")
  }
}

extension HybridInferenceTests {
  @MainActor func testBundledModelCheckpointAfterScheduledCheck() async throws {
    let model = try await ChronosCoreMLForecaster.load()
    let pipeline = AnomalyPipeline(forecaster: model)
    for i in 0...1500 {
      let wave = sin(Double(i) * 0.2) * 0.03
      pipeline.ingest(reading(i, 0.1 + wave + (i > 875 ? 1.2 : 0)))
      if i == 750 {
        let scheduled = try await pipeline.evaluate(at: 30, lookback: 30, spacing: 10)
        XCTAssertEqual(scheduled?.risk.level, .low)
      }
    }
    let result = try await pipeline.evaluate(at: 60, lookback: 60, spacing: 5, checkpoint: true)
    XCTAssertEqual(result?.channelScores.count, 4)
    XCTAssertEqual(result?.risk.level, .high)
  }
}
