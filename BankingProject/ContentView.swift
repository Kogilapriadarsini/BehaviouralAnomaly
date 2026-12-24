import SwiftUI
import WFBehaviouralAnomaly

private struct WindowAttachment: UIViewRepresentable {
  let engine: BehavioralAnomalyEngine
  final class Probe: UIView {
    weak var engine: BehavioralAnomalyEngine?
    override func didMoveToWindow() {
      super.didMoveToWindow()
      if let window { engine?.attach(to: window) }
    }
  }
  func makeUIView(context: Context) -> Probe {
    let probe = Probe()
    probe.engine = engine
    probe.isUserInteractionEnabled = false
    return probe
  }
  func updateUIView(_ uiView: Probe, context: Context) {}
}

enum BankTab: Hashable {
  case accounts
  case action(BankAction)
  case menu
}

struct ContentView: View {
  @StateObject private var bank = DemoBank()
  @State private var tab = BankTab.accounts
  var body: some View {
    Group {
      if bank.signedIn {
        TabView(selection: $tab) {
          AccountsScreen(tab: $tab).tabItem { Label("Accounts", systemImage: "building.columns") }
            .tag(BankTab.accounts)
          ForEach(BankAction.allCases) { action in
            MoneyScreen(action: action, tab: $tab).tabItem {
              Label(action.rawValue, systemImage: action.symbol)
            }.tag(BankTab.action(action))
          }
          NavigationStack {
            List {
              Section {
                ProfileRow()
              }
              Section("Banking") {
                ForEach(BankAction.allCases) { action in
                  Button {
                    tab = .action(action)
                  } label: {
                    Label(action.title, systemImage: action.symbol)
                  }
                }
              }
              Section("Security") {
                NavigationLink {
                  AnomalyScreen(monitor: bank.monitor)
                } label: {
                  Label("Behavioral Anomaly", systemImage: "waveform.path.ecg.rectangle")
                }.accessibilityIdentifier("monitorMenu")
                LabeledContent("Monitoring", value: bank.monitoring ? "Enabled" : "Off")
              }
              Section {
                Button("Sign off") { bank.signOut() }
              } footer: {
                Text("Canyon Bank is a simulation. All accounts and transactions are fictional.")
              }
            }.navigationTitle("Menu")
          }.tabItem { Label("Menu", systemImage: "line.3.horizontal") }.tag(BankTab.menu)
        }
      } else {
        SignOnScreen()
      }
    }
    .environmentObject(bank)
    .tint(.bankRed)
    .preferredColorScheme(.light)
    .background(WindowAttachment(engine: bank.monitor.engine))
    .onChange(of: bank.signedIn) { signedIn in if !signedIn { tab = .accounts } }
  }
}
