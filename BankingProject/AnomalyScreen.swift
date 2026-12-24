import SwiftUI
import WFBehaviouralAnomaly

struct AnomalyScreen: View {
  @EnvironmentObject var bank: DemoBank
  @ObservedObject var monitor: BehavioralAnomalyViewModel
  private var active: Bool { bank.monitoring }
  #if DEBUG
    @State private var checkpoint: AnomalyCheckpoint = .payment
    @State private var checkResult: AnomalyCheckpointResult?
    @State private var checking = false
    @State private var replay: AnomalyAssessment?
    @State private var running = false
    @State private var failure: String?
  #endif
  var body: some View {

    Form {
      Section("Live session") {
        Text(
          "Shadow mode observes device motion and touch timing while this app is open. It never asks for authentication."
        ).font(.footnote).foregroundStyle(.secondary)
        Button(active ? "Stop monitoring" : "Start monitoring") {
          bank.setMonitoring(!active)
          #if DEBUG
            checkResult = nil
          #endif

        }
        if active {
          #if DEBUG
            RiskMonitorDebugView(monitor)
          #else
            Text(monitor.riskSignal?.level.rawValue.capitalized ?? "No current assessment")
          #endif
          if monitor.state == .running && monitor.assessment == nil {
            Text(
              "Waiting for motion or touch samples. On Simulator, try repeated taps or swipes."
            ).font(.footnote)
          }
        }
      }
      if !bank.checks.isEmpty {
        Section("Recent checkpoints") {
          ForEach(bank.checks) { check in
            VStack(alignment: .leading, spacing: 6) {
              HStack {
                Text(check.point.rawValue.capitalized).font(.headline)
                Spacer()
                Text(check.time, style: .time).font(.caption).foregroundStyle(.secondary)
              }
              Text(check.summary).font(.subheadline)
              if check.result.shouldStepUp { Text("Step-up recommended").font(.caption) }
            }
          }
        }
      }
      #if DEBUG
        if active {
          Section("On-demand assessment") {
            Picker("Checkpoint", selection: $checkpoint) {
              ForEach(AnomalyCheckpoint.allCases, id: \.self) { point in
                Text(point.rawValue.capitalized).tag(point)
              }
            }.onChange(of: checkpoint) { _ in checkResult = nil }
            Button(checking ? "Checking…" : "Assess now") {
              checking = true
              Task {
                let result = await bank.assess(checkpoint)?.result
                if active { checkResult = result }
                checking = false
              }
            }
            if let checkResult {
              LabeledContent(
                "Signal", value: checkResult.signal?.level.rawValue.capitalized ?? "Unavailable")
              LabeledContent(
                "Step-up recommended", value: checkResult.shouldStepUp ? "Yes" : "No")
            }
            Text(
              "Scheduled checks run every 30 seconds. Assess now checks up to 60 seconds of buffered activity."
            ).font(.footnote).foregroundStyle(.secondary)
          }.disabled(checking)
        }
        Section("Synthetic replay") {
          if active { Text("Stop live monitoring to run a synthetic replay.").font(.footnote) }
          Button("Run sensor-window replay") { run(false) }
          Button("Simulate a handover") { run(true) }
          if running { ProgressView("Scoring eight windows…") }
          if let failure { Text(failure) }
          if let replay {
            LabeledContent("Risk", value: replay.risk.level.rawValue.capitalized)
            LabeledContent(
              "Smoothed score",
              value: replay.risk.smoothedScore.formatted(.number.precision(.fractionLength(3))))
            ForEach(replay.channelScores, id: \.channel) { item in
              LabeledContent(
                item.channel.rawValue,
                value: item.score.formatted(.number.precision(.fractionLength(3))))
            }
          }
        }.disabled(running || active)
      #endif
    }.navigationTitle("Behavioral Anomaly")
  }
  #if DEBUG
    private func run(_ takeover: Bool) {
      running = true
      failure = nil
      replay = nil
      Task {
        defer { running = false }
        do { replay = try await DebugSensorReplay.run(takeover: takeover) } catch {
          failure = error.localizedDescription
        }
      }
    }
  #endif
}
