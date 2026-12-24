import XCTest

@testable import WFBehaviouralAnomaly

@MainActor final class TestSensors: MotionSensorSource, TouchEventSource, DeviceConditionsProviding
{
  var isAvailable = true
  var current = DeviceConditions()
  var callback: (@MainActor (MotionReading) -> Void)?
  var touchEnabled = false
  func startMotion(rate: Double, receive: @escaping @MainActor (MotionReading) -> Void) {
    callback = receive
  }
  func stopMotion() { callback = nil }
  func startTouch(receive: @escaping @MainActor (TouchEvent) -> Void) { touchEnabled = true }
  func stopTouch() { touchEnabled = false }
  func startMonitoring() {}
  func stopMonitoring() {}
}
final class Flags: AnomalyFeatureFlagProviding {
  var isEnabled = true, shadowMode = true, isCrossSessionProfileEnabled = false
  var thresholdOverride: AnomalyThresholds?
}
final class EngineTests: XCTestCase {
  @MainActor func testLifecycle() async throws {
    let sensors = TestSensors()
    let flags = Flags()
    let store = InMemoryBaselineStore()
    let profiles = InMemoryHandlingProfileStore()
    profiles.save(.init(modelVersion: "test"), for: "a")
    var context = AnomalyContext(
      configuration: configuration(), motionSource: sensors, touchSource: sensors,
      deviceConditions: sensors, baselineStore: store, profileStore: profiles, featureFlags: flags,
      makeForecaster: { FixtureModel() })
    context.clock = { 1.5 }
    let engine = BehavioralAnomalyEngine(context: context)
    engine.start(userKey: "")
    XCTAssertEqual(engine.state, .idle)
    engine.start(userKey: "a")
    for _ in 0..<100 where engine.state != .running { await Task.yield() }
    XCTAssertEqual(engine.state, .running)
    XCTAssertNil(profiles.load("a"))
    let callback = try XCTUnwrap(sensors.callback)
    for i in 0..<36 { callback(reading(i)) }
    await engine.tick()
    XCTAssertEqual(engine.currentSignal()?.channelCount, 4)
    engine.pause()
    XCTAssertNil(engine.currentSignal())
    XCTAssertFalse(sensors.touchEnabled)
    XCTAssertEqual(store.load("a")?.sessionCount, 1)
    engine.resume()
    for _ in 0..<100 where engine.state != .running { await Task.yield() }
    for i in 0..<36 { callback(reading(i)) }
    await engine.tick()
    XCTAssertNil(engine.currentSignal())
    flags.isEnabled = false
    await engine.tick()
    XCTAssertEqual(engine.state, .disabled)
    XCTAssertFalse(sensors.touchEnabled)
    engine.deleteBaseline(userKey: "a")
    XCTAssertNil(store.load("a"))
  }
  @MainActor func testMissingModel() async {
    let sensors = TestSensors()
    let context = AnomalyContext(
      motionSource: sensors, touchSource: sensors, deviceConditions: sensors,
      baselineStore: InMemoryBaselineStore(), profileStore: InMemoryHandlingProfileStore(),
      makeForecaster: { throw ForecastingError.modelNotFound })
    let engine = BehavioralAnomalyEngine(context: context)
    engine.start(userKey: "a")
    for _ in 0..<100 where engine.state == .idle { await Task.yield() }
    XCTAssertEqual(engine.state, .modelUnavailable("model_load_failed"))
    XCTAssertNil(engine.currentSignal())
    XCTAssertFalse(sensors.touchEnabled)
    engine.stop()
  }
}

@MainActor private final class Responder: AnomalyRiskResponding {
  var requests = [AnomalyRiskSignal]()
  func requestStepUp(for signal: AnomalyRiskSignal) { requests.append(signal) }
}
extension EngineTests {
  #if DEBUG
    @MainActor func testHighTransitionAndShadow() async {
      for shadow in [true, false] {
        let flags = Flags()
        let sensors = TestSensors()
        let responder = Responder()
        flags.shadowMode = shadow
        var context = AnomalyContext(
          motionSource: sensors, touchSource: sensors, deviceConditions: sensors,
          baselineStore: InMemoryBaselineStore(), profileStore: InMemoryHandlingProfileStore(),
          featureFlags: flags, makeForecaster: { FixtureModel() })
        context.forcedRisk = .high
        let engine = BehavioralAnomalyEngine(context: context)
        engine.responder = responder
        engine.start(userKey: "user")
        for _ in 0..<100 where engine.state != .running { await Task.yield() }
        await engine.tick()
        await engine.tick()
        XCTAssertEqual(responder.requests.count, shadow ? 0 : 1)
        sensors.current.thermal = true
        await engine.tick()
        XCTAssertEqual(engine.state, .paused("thermal"))
        XCTAssertNil(engine.currentSignal())
        engine.stop()
      }
    }
  #endif
  @MainActor func testCleanSessionAndUnenrollment() async {
    let flags = Flags()
    let sensors = TestSensors()
    let profiles = InMemoryHandlingProfileStore()
    let store = InMemoryBaselineStore()
    flags.isCrossSessionProfileEnabled = true
    var context = AnomalyContext(
      configuration: configuration(), motionSource: sensors, touchSource: sensors,
      deviceConditions: sensors, baselineStore: store, profileStore: profiles, featureFlags: flags,
      makeForecaster: { FixtureModel() })
    context.clock = { 1.5 }
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    context.installMarkerDefaults = defaults
    profiles.save(.init(modelVersion: "old"), for: "deleted")
    store.save(.init(modelVersion: "old"), for: "deleted")
    let engine = BehavioralAnomalyEngine(context: context)
    engine.start(userKey: "user")
    for _ in 0..<100 where engine.state != .running { await Task.yield() }
    XCTAssertNil(store.load("deleted"))
    XCTAssertNil(profiles.load("deleted"))
    for i in 0..<36 { sensors.callback?(reading(i)) }
    await engine.tick()
    engine.stop()
    XCTAssertEqual(profiles.load("user")?.samples["pitch"]?.count, 1)
    engine.deleteBaseline(userKey: "user")
    XCTAssertNil(profiles.load("user"))
    XCTAssertNil(store.load("user"))
  }
}

extension EngineTests {
  @MainActor func testDefaultProfileIsReusedOnlyForTheSameUser() async throws {
    let sensors = TestSensors()
    let profiles = InMemoryHandlingProfileStore()
    var context = AnomalyContext(
      configuration: configuration(), motionSource: sensors, touchSource: sensors,
      deviceConditions: sensors, baselineStore: InMemoryBaselineStore(), profileStore: profiles,
      makeForecaster: { FixtureModel() })
    context.clock = { 1.5 }
    XCTAssertTrue(context.featureFlags.isCrossSessionProfileEnabled)
    XCTAssertTrue(context.featureFlags.shadowMode)

    func session(_ key: String, value: Double) async throws -> AnomalyRiskLevel {
      let engine = BehavioralAnomalyEngine(context: context)
      engine.start(userKey: key)
      defer { engine.stop() }
      for _ in 0..<100 where engine.state != .running { await Task.yield() }
      let receive = try XCTUnwrap(sensors.callback)
      for i in 0..<36 { receive(reading(i, value)) }
      await engine.tick()
      return try XCTUnwrap(engine.currentSignal()?.level)
    }

    for count in 1...2 {
      let result = try await session("owner", value: 0)
      XCTAssertEqual(result, .low)
      XCTAssertEqual(profiles.load("owner")?.samples["pitch"]?.count, count)
    }
    let other = try await session("other", value: 10)
    let changed = try await session("owner", value: 10)
    XCTAssertEqual(other, .low)
    XCTAssertEqual(changed, .medium)
    XCTAssertEqual(profiles.load("owner")?.samples["pitch"]?.count, 2)
  }
}
