import Foundation

#if os(iOS)
  import UIKit
#endif

@MainActor public final class BehavioralAnomalyEngine {
  public private(set) var state: AnomalyDetectorState = .idle
  public private(set) var assessment: AnomalyAssessment?
  public private(set) var latencyMS = 0
  public var onUpdate: ((AnomalyDetectorState, AnomalyAssessment?) -> Void)?
  public weak var responder: (any AnomalyRiskResponding)?
  private let context: AnomalyContext
  private var events: any AnomalyEventReporting { context.eventReporter }
  private var flags: any AnomalyFeatureFlagProviding { context.featureFlags }
  private var pipeline: AnomalyPipeline?
  private var user: String?
  private var generation = 0
  private var windows = 0
  private var lastScheduledCheck: Double?
  private var observers = [NSObjectProtocol]()
  private var timer: Task<Void, Never>?
  private var version = ""
  private var background = false
  private var storing = true
  private var profileEnabled = false
  private var previous: AnomalyRiskLevel = .low
  public init(context: AnomalyContext? = nil) {
    var configured = context ?? AnomalyEnvironment.current
    configured.configuration.sanitize()
    self.context = configured
    #if os(iOS)
      background = UIApplication.shared.applicationState == .background
      observe(UIApplication.didEnterBackgroundNotification) { $0.pause() }
      observe(UIApplication.willEnterForegroundNotification) { $0.resume() }
    #endif
    if let provider = self.context.modelProvider {
      let token = NotificationCenter.default.addObserver(
        forName: ChronosModelProvider.modelInstalledNotification, object: nil, queue: .main
      ) { [weak self] note in
        guard note.object as? ChronosModelProvider === provider else { return }
        Task { @MainActor in
          guard let self, self.user != nil, !self.background, case .modelUnavailable = self.state
          else { return }
          self.activate()
        }
      }
      observers.append(token)
    }
  }
  private func observe(
    _ name: Notification.Name, action: @escaping @MainActor (BehavioralAnomalyEngine) -> Void
  ) {
    observers.append(
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
        [weak self] _ in
        MainActor.assumeIsolated { if let self { action(self) } }
      })
  }
  deinit {
    timer?.cancel()
    for token in observers { NotificationCenter.default.removeObserver(token) }
  }
  #if os(iOS)
    public func attach(to window: UIWindow) {
      (context.touchSource as? TouchDynamicsObserver)?.attach(to: window)
    }
  #endif
  private func publish(_ state: AnomalyDetectorState, _ result: AnomalyAssessment? = nil) {
    self.state = state
    assessment = result
    onUpdate?(state, result)
  }
  public func currentSignal() -> AnomalyRiskSignal? {
    guard flags.isEnabled, state == .running, let assessment else { return nil }
    return .init(
      level: assessment.risk.level, score: assessment.risk.smoothedScore, modelVersion: version,
      isCalibrating: assessment.isCalibrating, channelCount: assessment.channelScores.count)
  }
  public func start(userKey: String) {
    guard !userKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, user != userKey else {
      return
    }
    if user != nil { stop() }
    user = userKey
    if background {
      publish(.paused("background"))
      return
    }
    activate()
  }
  private func activate() {
    guard let key = user else { return }
    guard flags.isEnabled else {
      disable()
      return
    }
    if !flags.isCrossSessionProfileEnabled {
      context.profileStore.delete(key)
      checkProfile()
    }
    generation += 1
    let id = generation
    timer = Task { [weak self, context] in
      if self?.pipeline == nil {
        let start = context.clock()
        do {
          let model = try await context.makeForecaster()
          guard let self, self.generation == id else { return }
          guard self.flags.isEnabled else {
            self.disable()
            return
          }
          self.version = model.modelVersion
          self.events.report(
            .modelLoaded(model.modelVersion, ms: Int((context.clock() - start) * 1000)))
          self.prepareStores()
          self.profileEnabled = self.storing && self.flags.isCrossSessionProfileEnabled
          let profile =
            self.profileEnabled
            ? (context.profileStore.load(key) ?? HandlingProfile(modelVersion: model.modelVersion))
            : nil
          self.pipeline = AnomalyPipeline(
            forecaster: model, configuration: context.configuration,
            baseline: self.storing ? context.baselineStore.load(key) : nil, profile: profile)
        } catch {
          guard let self, self.generation == id else { return }
          let reason =
            (error as? ModelDownloadError) == .downloading
            ? "model_downloading" : "model_load_failed"
          self.events.report(.modelLoadFailed(reason))
          self.publish(.modelUnavailable(reason))
          return
        }
      }
      guard self?.generation == id else { return }
      self?.startSensors(id)
      while !Task.isCancelled && self?.generation == id {
        let interval = context.configuration.interval(
          lowPower: context.deviceConditions.current.lowPower)
        do { try await Task.sleep(for: .seconds(interval), tolerance: .milliseconds(500)) } catch {
          return
        }
        await self?.tick()
      }
    }
  }
  private func prepareStores() {
    storing = true
    let marker = "WFBehaviouralAnomaly.installed.v1"
    if let defaults = context.installMarkerDefaults, !defaults.bool(forKey: marker) {
      storing = context.baselineStore.deleteAll() && context.profileStore.deleteAll()
      if storing { defaults.set(true, forKey: marker) }
    }
  }
  private func startSensors(_ id: Int) {
    lastScheduledCheck = context.clock()
    context.deviceConditions.startMonitoring()
    if context.motionSource.isAvailable {
      context.motionSource.startMotion(rate: context.configuration.motionSampleRate) {
        [weak self] reading in
        guard let self, self.generation == id else { return }
        self.pipeline?.ingest(reading)
      }
    } else {
      events.report(.sensorsUnavailable)
      publish(.sensorsUnavailable)
    }
    context.touchSource.startTouch { [weak self] event in
      guard let self, self.generation == id else { return }
      self.pipeline?.ingest(event)
    }
    publish(.running)
  }
  /// A checkpoint only advises the host. Scheduled transitions own responder callbacks.
  public func assessNow(for checkpoint: AnomalyCheckpoint) async -> AnomalyCheckpointResult {
    let id = generation
    func finish(_ fresh: AnomalyRiskSignal? = nil) -> AnomalyCheckpointResult {
      let valid =
        id == generation && !Task.isCancelled && flags.isEnabled && !background
        && !context.deviceConditions.current.thermal
      let measured = valid ? fresh : nil
      let challenge = measured?.level == .high && !flags.shadowMode
      let fallback = id == generation ? currentSignal() : nil
      events.report(
        .checkpointAssessed(checkpoint, measured: measured != nil, shouldStepUp: challenge))
      return .init(signal: measured ?? fallback, shouldStepUp: challenge)
    }
    guard flags.isEnabled else {
      if user != nil { disable() }
      return finish()
    }
    guard let pipeline, state == .running, !background, !Task.isCancelled else { return finish() }
    let conditions = context.deviceConditions.current
    guard !conditions.thermal else { return finish() }
    checkProfile()
    pipeline.thresholdOverride = flags.thresholdOverride
    #if DEBUG
      if let level = context.forcedRisk {
        return finish(
          .init(
            level: level, score: level == .high ? 0.9 : (level == .medium ? 0.5 : 0.1),
            modelVersion: version, isCalibrating: false, channelCount: 0))
      }
    #endif
    let config = context.configuration
    do {
      guard
        let assessment = try await pipeline.evaluate(
          at: context.clock(), conditions: conditions,
          lookback: config.checkpointLookback, spacing: config.checkpointSliceSpacing,
          checkpoint: true)
      else { return finish() }
      return finish(
        .init(
          level: assessment.risk.level, score: assessment.risk.smoothedScore,
          modelVersion: version, isCalibrating: assessment.isCalibrating,
          channelCount: assessment.channelScores.count))
    } catch {
      if generation == id { events.report(.inferenceFailed("checkpoint_failed")) }
      return finish()
    }
  }

  func tick() async {
    guard let pipeline, !background else { return }
    guard flags.isEnabled else {
      disable()
      return
    }
    checkProfile()
    let conditions = context.deviceConditions.current
    if conditions.thermal {
      if state != .paused("thermal") {
        events.report(.paused("thermal"))
        publish(.paused("thermal"))
      }
      return
    }
    if state != .running { publish(.running) }
    pipeline.thresholdOverride = flags.thresholdOverride
    let id = generation
    let start = context.clock()
    #if DEBUG
      if let level = context.forcedRisk {
        let score = level == .low ? 0.1 : (level == .medium ? 0.5 : 0.9)
        handle(
          .init(
            risk: .init(windowScore: score, smoothedScore: score, level: level), channelScores: [],
            isCalibrating: false))
        return
      }
    #endif
    do {
      let config = context.configuration
      let hybrid = config.inferenceMode == .hybrid
      let elapsed = max(0, start - (lastScheduledCheck ?? start))
      // Ignore timer leeway when deciding whether another historical slice is due.
      let lookback =
        abs(elapsed - config.backgroundInferenceInterval) <= 1
        ? config.backgroundInferenceInterval : elapsed
      let result = try await pipeline.evaluate(
        at: start, conditions: conditions,
        lookback: hybrid ? lookback : 0, spacing: hybrid ? config.backgroundSliceSpacing : 0)
      guard id == generation else { return }
      guard flags.isEnabled else {
        disable()
        return
      }
      lastScheduledCheck = start
      guard let result else {
        if assessment != nil { publish(.running) }
        return
      }
      latencyMS = Int((context.clock() - start) * 1000)
      events.report(.inferenceCompleted(ms: latencyMS, channelCount: result.channelScores.count))
      windows += 1
      if windows % 12 == 0 { save() }
      handle(result)
    } catch {
      if id == generation {
        events.report(.inferenceFailed("prediction_failed"))
        publish(.running)
      }
    }
  }
  private func handle(_ result: AnomalyAssessment) {
    let old = previous
    previous = result.risk.level
    let id = generation
    publish(.running, result)
    guard id == generation, old != previous, let signal = currentSignal() else { return }
    events.report(
      .riskChanged(from: old, to: previous, score: signal.score, shadow: flags.shadowMode))
    if previous == .high && !flags.shadowMode, let responder {
      events.report(.stepUpRequested)
      responder.requestStepUp(for: signal)
    }
  }
  public func stepUpCompleted(success: Bool) {
    guard let pipeline else { return }
    pipeline.stepUpCompleted(success: success, at: context.clock())
    events.report(.stepUpCompleted(success))
    if success {
      previous = .low
      publish(state)
    }
  }
  private func checkProfile() {
    if profileEnabled && !flags.isCrossSessionProfileEnabled, let user {
      profileEnabled = false
      pipeline?.disableProfile()
      context.profileStore.delete(user)
    }
  }
  private func save() {
    guard let user, let pipeline, storing else { return }
    checkProfile()
    context.baselineStore.save(pipeline.calibrator.baseline, for: user)
    if profileEnabled, let p = pipeline.profileForSaving() {
      context.profileStore.save(p, for: user)
    }
  }
  private func suspend() {
    generation += 1
    timer?.cancel()
    timer = nil
    context.motionSource.stopMotion()
    context.touchSource.stopTouch()
    context.deviceConditions.stopMonitoring()
    save()
    pipeline?.clearBuffers()
  }
  func pause() {
    background = true
    guard user != nil else { return }
    suspend()
    events.report(.paused("background"))
    publish(.paused("background"))
  }
  func resume() {
    guard background else { return }
    background = false
    if user != nil { activate() }
  }
  private func disable() {
    stop()
    publish(.disabled)
  }
  public func stop() {
    suspend()
    pipeline = nil
    user = nil
    previous = .low
    windows = 0
    latencyMS = 0
    publish(.idle)
  }
  public func deleteBaseline(userKey: String) {
    if user == userKey { stop() }
    context.baselineStore.delete(userKey)
    context.profileStore.delete(userKey)
    events.report(.baselineReset)
  }
}
