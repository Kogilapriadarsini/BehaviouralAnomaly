#if DEBUG
  import SwiftUI
  public struct RiskMonitorDebugView: View {
    @ObservedObject var monitor: BehavioralAnomalyViewModel
    public init(_ monitor: BehavioralAnomalyViewModel) { self.monitor = monitor }
    public var body: some View {
      VStack(alignment: .leading, spacing: 10) {
        Text(String(describing: monitor.state)).foregroundStyle(.secondary)
        if let a = monitor.assessment {
          LabeledContent("Risk", value: a.risk.level.rawValue.capitalized).accessibilityIdentifier(
            "behavioralAnomaly.riskLevel")
          LabeledContent(
            "Smoothed", value: a.risk.smoothedScore.formatted(.number.precision(.fractionLength(3)))
          )
          LabeledContent(
            "Window", value: a.risk.windowScore.formatted(.number.precision(.fractionLength(3))))
          LabeledContent("Inference", value: "\(monitor.engine.latencyMS) ms")
          LabeledContent("Calibration", value: a.isCalibrating ? "Learning" : "Ready")
          Divider()
          ForEach(a.channelScores, id: \.channel) { item in
            LabeledContent(
              item.channel.rawValue,
              value: item.score.formatted(.number.precision(.fractionLength(3))))
          }
        }
      }.font(.system(.footnote, design: .monospaced)).accessibilityElement(children: .contain)
        .accessibilityIdentifier("behavioralAnomaly.debugMonitor")
    }
  }

  /// Run the same pipeline without touching live sensors or the user's stores.
  @MainActor public enum DebugSensorReplay {
    public static func run(takeover: Bool) async throws -> AnomalyAssessment {
      let model = try await ChronosCoreMLForecaster.load()
      let pipeline = AnomalyPipeline(forecaster: model)
      var last: AnomalyAssessment?
      var index = 0
      for window in 0..<8 {
        let shift = takeover && window > 0
        for _ in 0..<(window == 0 ? 528 : 125) {
          let t = Double(index) / 25
          let wave = sin(Double(index) * 0.2) * 0.03
          let offset = shift ? 1.2 : 0
          pipeline.ingest(
            MotionReading(
              timestamp: t, accelerationMagnitude: 0.1 + wave + offset,
              rotationRateMagnitude: 0.2 - wave + offset, pitch: 0.3 + wave - offset,
              roll: 0.05 - wave + offset))
          if index % 10 == 0 {
            pipeline.ingest(.swipe(timestamp: t, velocity: (shift ? 2200 : 250) + wave * 300))
          }
          if index % (shift ? 4 : 12) == 1 { pipeline.ingest(.tap(timestamp: t + wave)) }
          index += 1
        }
        last = try await pipeline.evaluate(at: Double(index) / 25)
      }
      guard let last else { throw ForecastingError.invalidOutput }
      return last
    }
  }
#endif
