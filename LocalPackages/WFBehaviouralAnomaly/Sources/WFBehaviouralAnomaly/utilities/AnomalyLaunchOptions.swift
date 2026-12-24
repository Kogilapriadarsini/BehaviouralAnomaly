import Foundation

@MainActor public enum AnomalyLaunchOptions {
  public static func makeDefaultContext(
    modelSource: ChronosModelSource? = nil,
    eventReporter: any AnomalyEventReporting = NoAnomalyEvents()
  ) -> AnomalyContext {
    var context = AnomalyContext(
      motionSource: CoreMotionSensorSource(), touchSource: TouchDynamicsObserver(),
      deviceConditions: SystemDeviceConditionsProvider(),
      baselineStore: KeychainBaselineStore(service: "com.wellsfargo.behavioralanomaly.baseline"),
      profileStore: KeychainHandlingProfileStore(
        service: "com.wellsfargo.behavioralanomaly.profile"), eventReporter: eventReporter,
      modelSource: modelSource)
    context.installMarkerDefaults = .standard
    #if DEBUG
      let args = ProcessInfo.processInfo.arguments
      func argument(_ flag: String) -> String? {
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
      }
      if let name = argument("-behavioralAnomalyReplay"), ChronosModelManifest.safe(name),
        !name.contains(".."), let url = Bundle.main.url(forResource: name, withExtension: "json"),
        let data = try? Data(contentsOf: url),
        let recording = try? JSONDecoder().decode(SensorRecording.self, from: data)
      {
        let source = ReplaySensorSource(recording, loop: true)
        context.motionSource = source
        context.touchSource = source
        context.installMarkerDefaults = nil
        context.baselineStore = InMemoryBaselineStore()
        context.profileStore = InMemoryHandlingProfileStore()
      }
      context.forcedRisk = argument("-behavioralAnomalyForceRisk").flatMap(AnomalyRiskLevel.init)
    #endif
    return context
  }
}
