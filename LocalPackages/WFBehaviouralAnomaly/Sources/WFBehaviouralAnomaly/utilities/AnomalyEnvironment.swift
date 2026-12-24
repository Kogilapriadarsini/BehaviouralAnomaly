import Foundation

@MainActor public struct AnomalyContext {
  public var configuration: AnomalyConfiguration
  public var motionSource: any MotionSensorSource
  public var touchSource: any TouchEventSource
  public var deviceConditions: any DeviceConditionsProviding
  public var baselineStore: any SessionStore<UserBaseline>
  public var profileStore: any SessionStore<HandlingProfile>
  public var featureFlags: any AnomalyFeatureFlagProviding
  public var eventReporter: any AnomalyEventReporting
  public var clock: () -> Double = { ProcessInfo.processInfo.systemUptime }
  public let modelProvider: ChronosModelProvider?
  let makeForecaster: () async throws -> any TimeSeriesForecasting
  var installMarkerDefaults: UserDefaults?
  #if DEBUG
    var forcedRisk: AnomalyRiskLevel?
  #endif
  public init(
    configuration: AnomalyConfiguration = .init(), motionSource: any MotionSensorSource,
    touchSource: any TouchEventSource, deviceConditions: any DeviceConditionsProviding,
    baselineStore: any SessionStore<UserBaseline>, profileStore: any SessionStore<HandlingProfile>,
    featureFlags: any AnomalyFeatureFlagProviding = StaticAnomalyFeatureFlags(),
    eventReporter: any AnomalyEventReporting = NoAnomalyEvents(),
    modelSource: ChronosModelSource? = nil,
    makeForecaster: (() async throws -> any TimeSeriesForecasting)? = nil
  ) {
    self.configuration = configuration
    self.configuration.sanitize()
    self.motionSource = motionSource
    self.touchSource = touchSource
    self.deviceConditions = deviceConditions
    self.baselineStore = baselineStore
    self.profileStore = profileStore
    self.featureFlags = featureFlags
    self.eventReporter = eventReporter
    if let makeForecaster {
      self.makeForecaster = makeForecaster
      modelProvider = nil
    } else {
      let provider = ChronosModelProvider(source: modelSource, events: eventReporter)
      modelProvider = provider
      self.makeForecaster = { try await provider.makeForecaster() }
    }
  }
}
@MainActor public enum AnomalyEnvironment {
  private static var stack = [AnomalyContext]()
  private static let root = AnomalyLaunchOptions.makeDefaultContext()
  public static var current: AnomalyContext { stack.last ?? root }
  public static func push(_ context: AnomalyContext) { stack.append(context) }
  public static func pop() { _ = stack.popLast() }
}
