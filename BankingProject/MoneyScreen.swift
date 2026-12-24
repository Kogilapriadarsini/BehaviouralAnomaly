import WFBehaviouralAnomaly
import SwiftUI

struct MoneyScreen: View {
  @EnvironmentObject var bank: DemoBank
  let action: BankAction
  @Binding var tab: BankTab
  @State private var account = Account.checking
  @State private var amount = ""
  @State private var payee = "Canyon Electric"
  @State private var front = false
  @State private var back = false
  @State private var review: BankOrder?
  @FocusState private var editing: Bool

  private var order: BankOrder? {
    guard let cents = BankOrder.parse(amount) else { return nil }
    return BankOrder(action: action, account: account, cents: cents, payee: payee)
  }
  private var ready: Bool {
    guard let order, bank.valid(order) else { return false }
    return action != .deposit || (front && back)
  }
  var body: some View {
    NavigationStack {
      Form {
        Section {
          Picker(action == .deposit ? "Deposit to" : "From", selection: $account) {
            ForEach(Account.allCases) { item in Text(item.label).tag(item) }
          }
          LabeledContent("Available", value: bank.balances[account, default: 0].dollars)
        }
        switch action {
        case .payment:
          Section {
            Picker("Payee", selection: $payee) {
              ForEach(
                ["Canyon Electric", "Valley Internet", "Mesa Water", "Summit Wireless"], id: \.self
              ) { Text($0) }
            }
            LabeledContent("Send on", value: Date.now.formatted(date: .abbreviated, time: .omitted))
          }
        case .transfer:
          Section {
            LabeledContent("To", value: account.other.label)
            LabeledContent("Delivery", value: "Immediately")
          }
        case .deposit:
          Section {
            sampleSide("Front", selected: $front)
            sampleSide("Back", selected: $back)
          } header: {
            Text("Sample check")
          } footer: {
            Text("Tap each side to simulate a photo. No camera or real check required.")
          }
        }
        Section {
          HStack {
            Text("$").foregroundStyle(.secondary)
            TextField("0.00", text: $amount).keyboardType(.decimalPad).focused($editing)
              .accessibilityLabel("Amount").accessibilityIdentifier("amount")
          }.font(.title2.monospacedDigit())
          if !amount.isEmpty && order == nil {
            Text("Enter a positive amount with up to two decimal places.").font(.footnote)
              .foregroundStyle(Color.bankRed)
          } else if let order, !bank.valid(order) {
            Text("This amount exceeds the available balance.").font(.footnote).foregroundStyle(
              Color.bankRed)
          }
        } header: {
          Text("Amount in USD")
        }
        Section {
          Button("Review") {
            editing = false
            review = order
          }.buttonStyle(BankButton()).disabled(!ready).accessibilityIdentifier("review")
        } footer: {
          Text(
            action == .deposit
              ? "Demo deposits are credited immediately."
              : "A behavioral check runs when you confirm. No money leaves this demo.")
        }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
      }.navigationTitle(action.title).scrollDismissesKeyboard(.interactively)
        .toolbar {
          ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("Done") { editing = false }
          }
        }
        .sheet(item: $review) { order in
          ReviewScreen(order: order) {
            amount = ""
            front = false
            back = false
            review = nil
            tab = .accounts
          }
        }
    }
  }
  private func sampleSide(_ name: String, selected: Binding<Bool>) -> some View {
    Button {
      selected.wrappedValue.toggle()
    } label: {
      HStack {
        Image(systemName: selected.wrappedValue ? "checkmark.circle.fill" : "camera")
        Text(selected.wrappedValue ? "\(name) added" : "Add \(name.lowercased())")
        Spacer()
        if selected.wrappedValue {
          VStack(alignment: .leading, spacing: 4) {
            Text(name == "Front" ? "SAMPLE  ·  0104" : "ENDORSED").font(.caption2.monospaced())
            Divider()
            Capsule().frame(width: 55, height: 1)
          }.padding(7).frame(width: 120).background(
            Color.paper, in: RoundedRectangle(cornerRadius: 5))
        }
      }
    }.buttonStyle(.borderless)
  }
}

private struct ReviewScreen: View {
  @EnvironmentObject var bank: DemoBank
  @Environment(\.dismiss) var dismiss
  let order: BankOrder
  let done: () -> Void
  enum Phase {
    case review, processing
    case verify(CheckRecord)
    case posted(CheckRecord?)
    case failed
  }
  @State private var phase = Phase.review
  private var locked: Bool {
    switch phase {
    case .review, .failed: false
    default: true
    }
  }
  private var confirmTitle: String {
    switch order.action {
    case .deposit: "Deposit check"
    case .transfer: "Confirm transfer"
    case .payment: "Pay bill"
    }
  }
  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 22) {
          if case .posted = phase {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 52)).foregroundStyle(
              .green)
            Text("Demo transaction complete").font(.title2.bold()).accessibilityIdentifier(
              "receipt")
          }
          Text(order.cents.dollars).font(.largeTitle.bold()).monospacedDigit()
          VStack(spacing: 16) {
            LabeledContent(
              "From", value: order.action == .deposit ? "Sample check" : order.account.label)
            Divider()
            LabeledContent("To", value: order.destination)
            Divider()
            LabeledContent("Date", value: Date.now.formatted(date: .abbreviated, time: .omitted))
          }.padding().background(Color.paper, in: RoundedRectangle(cornerRadius: 14))
          switch phase {
          case .review:
            Text("Simulation only. This changes your demo balances.").font(.subheadline)
              .foregroundStyle(.secondary)
            Button(confirmTitle) {
              phase = .processing
              Task {
                switch await bank.submit(order) {
                case .posted(let check): phase = .posted(check)
                case .challenge(let check): phase = .verify(check)
                case .rejected: phase = .failed
                }
              }
            }.buttonStyle(BankButton()).accessibilityIdentifier("confirmOrder")
          case .processing: ProgressView("Processing…")
          case .verify(let record):
            Text("Demo verification required").font(.headline)
            Button("Simulate successful verification") {
              phase = bank.verify(order, record: record, success: true) ? .posted(record) : .failed
            }.buttonStyle(BankButton())
            Button("Cancel transaction") {
              _ = bank.verify(order, record: record, success: false)
              dismiss()
            }
          case .posted(let check):
            if let check {
              VStack(alignment: .leading, spacing: 8) {
                Label(
                  "\(check.point.rawValue.capitalized) assessment", systemImage: "waveform.path.ecg"
                )
                Text(check.summary).font(.headline)
                Text(
                  "The signal may reflect the last scheduled check if fresh data was unavailable."
                ).font(.footnote).foregroundStyle(.secondary)
              }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Button("Back to accounts", action: done).buttonStyle(BankButton())
          case .failed:
            Text("Transaction canceled. Your balances haven’t changed.")
            Button("Close") { dismiss() }
          }
        }.padding(24)
      }.navigationTitle("Review").navigationBarTitleDisplayMode(.inline)
        .toolbar {
          if !locked {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
          }
        }
    }.interactiveDismissDisabled(locked)
  }
}
