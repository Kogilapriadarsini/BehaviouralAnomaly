import Foundation

/// Session state is serialized with the engine. Only the model call suspends.
@MainActor final class AnomalyPipeline {
  private let model: any TimeSeriesForecasting
  private let c: AnomalyConfiguration
  let calibrator: BaselineCalibrator
  private let fusion: AnomalyScoreAggregator
  var thresholdOverride: AnomalyThresholds?
  private var motion: RingBuffer<MotionReading>
  private var touches: [SensorChannel: RingBuffer<TimedValue>]
  private var lastTouch: Double?
  private var lastTap: Double?
  private var scored: [SensorChannel: Double] = [:]
  private var anchors: [SensorChannel: [Double]] = [:]
  private var profile: HandlingProfile?
  private var candidates: [SensorChannel: [Double]] = [:]
  private var clean = 0
  private var tainted = false
  private var revision = 0
  init(
    forecaster: any TimeSeriesForecasting, configuration: AnomalyConfiguration = .init(),
    baseline: UserBaseline? = nil, profile: HandlingProfile? = nil
  ) {
    model = forecaster
    var config = configuration
    config.contextLength = forecaster.contextLength
    config.predictionLength = forecaster.predictionLength
    config.sanitize()
    c = config
    calibrator = BaselineCalibrator(
      configuration: config, baseline: baseline, modelVersion: forecaster.modelVersion)
    calibrator.beginSession()
    // Retain the context preceding the oldest slice, plus room for sensor jitter.
    let history = Int(
      ceil(
        max(config.backgroundInferenceInterval, config.checkpointLookback) * config.motionSampleRate
      ))
    motion = RingBuffer(
      capacity: (history + config.contextLength + config.motionObservedHorizon) * 3 / 2)
    let touchCapacity =
      config.touchBufferCapacity
      + Int(ceil(max(config.backgroundInferenceInterval, config.checkpointLookback) * 35))
    touches = [
      .swipeVelocity: .init(capacity: touchCapacity),
      .interTapInterval: .init(capacity: touchCapacity),
    ]
    fusion = AnomalyScoreAggregator(
      thresholds: calibrator.thresholds, alpha: config.ewmaAlpha,
      hysteresisMargin: config.hysteresisMargin,
      consecutiveWindowsForHigh: config.consecutiveWindowsForHigh,
      cooldownDuration: config.cooldownDuration)
    fusion.weights = config.channelWeights
    fusion.maxGapBeforeReset = config.maxGapBeforeReset
    if let profile {
      self.profile = HandlingProfile(modelVersion: forecaster.modelVersion)
      if profile.schemaVersion == 1 && profile.modelVersion == forecaster.modelVersion {
        for channel in SensorChannel.allCases {
          for sample in profile.contexts(channel, limit: config.contextLength).suffix(
            config.maxProfileSamplesPerChannel)
          {
            self.profile?.enroll(sample, channel: channel, cap: config.maxProfileSamplesPerChannel)
          }
        }
      }
    }
  }
  func ingest(_ reading: MotionReading) {
    guard reading.isValid, reading.timestamp > (motion.last?.timestamp ?? -.infinity) else {
      return
    }
    motion.append(reading)
  }
  func ingest(_ event: TouchEvent) {
    switch event {
    case .tap(let t):
      guard t.isFinite, t > (lastTouch ?? -.infinity) else { return }
      lastTouch = t
      if let previous = lastTap,
        (c.minInterTapInterval...c.maxInterTapInterval).contains(t - previous)
      {
        touches[.interTapInterval]?.append(.init(timestamp: t, value: log1p(t - previous)))
      }
      lastTap = t
    case .swipe(let t, let v):
      guard t.isFinite, t > (lastTouch ?? -.infinity), v.isFinite, v > 0 else { return }
      lastTouch = t
      touches[.swipeVelocity]?.append(.init(timestamp: t, value: log1p(v)))
    }
  }
  func clearBuffers() {
    revision += 1
    motion.clear()
    touches[.interTapInterval]?.clear()
    touches[.swipeVelocity]?.clear()
    lastTap = nil
    lastTouch = nil
    scored = [:]
  }
  func disableProfile() {
    revision += 1
    profile = nil
    candidates = [:]
  }
  func stepUpCompleted(success: Bool, at time: Double) {
    revision += 1
    fusion.stepUpCompleted(success: success, at: time)
    tainted = !success
    if success {
      anchors = [:]
      clean = 0
      candidates = [:]
      clearBuffers()
    }
  }
  func profileForSaving() -> HandlingProfile? {
    guard var result = profile, !tainted, clean >= c.minimumProfileSessionWindows else {
      return profile
    }
    for (channel, context) in candidates {
      result.enroll(context, channel: channel, cap: c.maxProfileSamplesPerChannel)
    }
    return result
  }
  private struct Window {
    enum Reference: Hashable {
      case recent, anchor
      case enrolled(Int)
    }
    let input: ChronosModelInput
    let actual: [Double]
    let reference: Reference
    let time: Double
    let raw: [Double]
  }
  private func windows(
    _ now: Double, _ conditions: DeviceConditions,
    after scored: [SensorChannel: Double], references: [SensorChannel: [Double]]
  ) -> [Window] {
    var result = [Window]()
    func add(_ channel: SensorChannel, _ series: [Double], _ h: Int, _ time: Double) {
      let raw = Array(series.dropLast(h).suffix(c.contextLength))
      let actual = Array(series.suffix(h))
      func append(_ context: [Double], _ reference: Window.Reference) {
        guard
          let input = ChronosPreprocessor.makeInput(
            context, contextLength: c.contextLength, channel: channel)
        else { return }
        result.append(
          Window(input: input, actual: actual, reference: reference, time: time, raw: raw))
      }
      append(raw, .recent)
      if let anchor = references[channel] { append(anchor, .anchor) }
      if let enrolled = profile?.contexts(channel, limit: c.contextLength),
        enrolled.count >= c.minimumProfileSamples
      {
        for (index, sample) in enrolled.enumerated() { append(sample, .enrolled(index)) }
      }
    }
    let readings = motion.values.prefix { $0.timestamp <= now }.suffix(
      (c.contextLength + c.motionObservedHorizon) * 3 / 2)
    if !conditions.isUserInMotion, let t = readings.last?.timestamp,
      (0...c.stalenessLimit).contains(now - t)
    {
      for channel in [SensorChannel.accelerationMagnitude, .rotationRateMagnitude, .pitch, .roll]
      where t > (scored[channel] ?? -.infinity) {
        let samples = readings.compactMap { r in
          r.value(for: channel).map { TimedValue(timestamp: r.timestamp, value: $0) }
        }
        let series = TimeSeriesResampler.resample(
          samples, count: c.contextLength + c.motionObservedHorizon, endTime: t,
          rate: c.motionSampleRate, maxGap: c.maxMotionGap)
        if series.filter(\.isFinite).count >= c.minimumMotionPoints {
          add(channel, series, c.motionObservedHorizon, t)
        }
      }
    }
    if !conditions.isAssistiveInputActive {
      for channel in [SensorChannel.swipeVelocity, .interTapInterval] {
        let values = Array(
          (touches[channel]?.values ?? []).prefix { $0.timestamp <= now }.suffix(
            c.touchBufferCapacity))
        let h = c.touchObservedHorizon
        guard let t = values.last?.timestamp, (0...c.touchStalenessLimit).contains(now - t),
          values.count >= c.minimumTouchPoints,
          values[values.count - max(1, h / 2)].timestamp > (scored[channel] ?? -.infinity)
        else { continue }
        add(channel, values.map(\.value), h, t)
      }
    }
    return result
  }
  /// Historical checks use one model batch. Only scheduled checks advance session state.
  func evaluate(
    at now: Double, conditions: DeviceConditions = .init(),
    lookback: Double = 0, spacing: Double = 0, checkpoint: Bool = false
  ) async throws -> AnomalyAssessment? {
    guard now.isFinite else { return nil }
    let duration = lookback.isFinite ? min(120, max(0, lookback)) : 0
    let step = spacing.isFinite && spacing > 0 ? max(5, spacing) : 0
    let count = step > 0 ? max(1, Int(ceil(duration / step))) : 1
    var cursor = checkpoint ? [:] : scored
    var references = anchors
    var batch = [Window]()
    var slices = [(time: Double, range: Range<Int>)]()
    for offset in (0..<count).reversed() {
      let time = now - Double(offset) * step
      let slice = windows(time, conditions, after: cursor, references: references)
      guard !slice.isEmpty else { continue }
      let start = batch.count
      batch.append(contentsOf: slice)
      slices.append((time, start..<batch.count))
      for w in slice where w.reference == .recent {
        let channel = w.input.channel
        cursor[channel] = w.time
        // Freeze the earliest available reference for the rest of this batch.
        if touches[channel] == nil && references[channel] == nil { references[channel] = w.raw }
      }
    }
    guard !batch.isEmpty else { return nil }
    if checkpoint {
      // A past anomalous window alone cannot authorize a challenge on stale sensors.
      guard
        batch.contains(where: { w in
          now - w.time
            <= (touches[w.input.channel] == nil ? c.stalenessLimit : c.touchStalenessLimit)
        })
      else { return nil }
    }
    // Anchors and enrolled contexts are fixed for this batch. Predict each once,
    // then compare its forecast with the different held-out samples at each time.
    var inputs = [ChronosModelInput]()
    var reusable = [SensorChannel: [Window.Reference: Int]]()
    let indices = batch.map { window -> Int in
      let channel = window.input.channel
      if let index = reusable[channel]?[window.reference] { return index }
      let index = inputs.count
      inputs.append(window.input)
      if window.reference != .recent {
        reusable[channel, default: [:]][window.reference] = index
      }
      return index
    }
    let current = revision
    let predictions = try await model.forecastForScoring(
      inputs, band: c.lowerQuantile...c.upperQuantile)
    guard revision == current, !Task.isCancelled else { return nil }
    guard predictions.count == inputs.count else { throw ForecastingError.invalidOutput }
    let forecasts = indices.map { predictions[$0] }
    let aggregator = checkpoint ? fusion.checkpointReplay() : fusion
    var latest: AnomalyAssessment?
    for slice in slices {
      if let assessment = consume(
        batch[slice.range], forecasts[slice.range], at: slice.time,
        fusion: aggregator, checkpoint: checkpoint)
      {
        latest = assessment
      }
    }
    return latest
  }

  private func consume(
    _ batch: ArraySlice<Window>, _ forecasts: ArraySlice<QuantileForecast>,
    at now: Double, fusion: AnomalyScoreAggregator, checkpoint: Bool
  ) -> AnomalyAssessment? {
    var recent = [SensorChannel: ChannelScore]()
    var anchor = [SensorChannel: ChannelScore]()
    var closest = [SensorChannel: ChannelScore]()
    for (w, f) in zip(batch, forecasts) {
      let ch = w.input.channel
      guard
        let score = AnomalyScorer.score(
          channel: ch, forecast: f, actual: w.actual, location: w.input.location,
          scale: w.input.scale, lowerQuantile: c.lowerQuantile, upperQuantile: c.upperQuantile,
          minimumBandHalfWidth: c.minimumBandHalfWidth, quantileLossCap: c.quantileLossCap,
          minimumObservedFraction: c.minimumObservedFraction,
          outsideFractionWeight: c.outsideFractionWeight)
      else { continue }
      switch w.reference {
      case .recent:
        recent[ch] = score
        if !checkpoint { scored[ch] = w.time }
      case .anchor: anchor[ch] = score
      case .enrolled: if score.score < (closest[ch]?.score ?? .infinity) { closest[ch] = score }
      }
    }
    let scores = SensorChannel.allCases.compactMap { ch -> ChannelScore? in
      guard let local = recent[ch] else { return nil }
      return [local, anchor[ch], closest[ch]].compactMap { $0 }.max { $0.score < $1.score }
    }
    fusion.thresholds = thresholdOverride ?? calibrator.thresholds
    fusion.thresholds.sanitize()
    guard let risk = fusion.add(scores, at: now) else { return nil }
    if checkpoint {
      return AnomalyAssessment(
        risk: risk, channelScores: scores, isCalibrating: calibrator.isCalibrating)
    }
    calibrator.record(windowScore: risk.windowScore, level: risk.level)
    if risk.level != .low { tainted = true } else { clean += 1 }
    for w in batch where w.reference == .recent && recent[w.input.channel] != nil {
      let ch = w.input.channel
      if touches[ch] == nil
        && (anchors[ch] == nil
          || (risk.level == .low && (anchor[ch]?.score ?? 1) < c.anchorRefreshScore))
      {
        anchors[ch] = w.raw
      }
      if profile != nil && risk.level == .low { candidates[ch] = w.raw }
    }
    return AnomalyAssessment(
      risk: risk, channelScores: scores, isCalibrating: calibrator.isCalibrating)
  }
}
