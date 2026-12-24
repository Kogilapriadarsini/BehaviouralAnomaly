import Combine
import Foundation
import WFBehaviouralAnomaly

enum Account: String, CaseIterable, Identifiable {
  case checking = "Everyday Checking"
  case savings = "Wayfinder Savings"
  var id: Self { self }
  var other: Self { self == .checking ? .savings : .checking }
  var suffix: String { self == .checking ? "4821" : "9064" }
  var label: String { "\(rawValue) •\(suffix)" }
  var symbol: String { self == .checking ? "creditcard" : "leaf" }
}

enum BankAction: String, CaseIterable, Identifiable {
  case transfer = "Transfer"
  case deposit = "Deposit"
  case payment = "Bill Pay"
  var id: Self { self }
  var title: String {
    switch self {
    case .transfer: "Transfer money"
    case .deposit: "Deposit a check"
    case .payment: "Pay a bill"
    }
  }
  var symbol: String {
    switch self {
    case .transfer: "arrow.left.arrow.right"
    case .deposit: "camera"
    case .payment: "doc.text"
    }
  }
  var checkpoint: AnomalyCheckpoint? {
    switch self {
    case .transfer: .transfer
    case .payment: .payment
    case .deposit: nil
    }
  }
}

extension Int {
  var dollars: String {
    (Decimal(self) / 100).formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
  }
}

struct BankOrder: Identifiable {
  let id = UUID()
  let action: BankAction
  let account: Account
  let cents: Int
  let payee: String
  var destination: String {
    switch action {
    case .payment: payee
    case .transfer: account.other.label
    case .deposit: account.label
    }
  }
  static func parse(_ text: String) -> Int? {
    let parts = text.replacingOccurrences(of: ",", with: ".").split(
      separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 1 || parts.count == 2, parts[0].count <= 7,
      parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
      let whole = Int(parts[0])
    else { return nil }
    let fraction = parts.count == 2 ? String(parts[1]) : ""
    guard fraction.count <= 2, let minor = Int((fraction + "00").prefix(2)) else { return nil }
    let amount = whole * 100 + minor
    return amount > 0 ? amount : nil
  }
}

struct Activity: Identifiable {
  let id = UUID()
  let account: Account
  let title: String
  let symbol: String
  let cents: Int
  let date: Date
}

struct CheckRecord: Identifiable {
  let id = UUID()
  let time = Date()
  let point: AnomalyCheckpoint
  let result: AnomalyCheckpointResult
  var summary: String {
    guard let signal = result.signal else { return "No signal available" }
    return
      "\(signal.level.rawValue.capitalized) · \(signal.score.formatted(.number.precision(.fractionLength(2))))"
  }
}

@MainActor final class DemoBank: ObservableObject {
  let monitor: BehavioralAnomalyViewModel
  @Published private(set) var signedIn = false
  @Published private(set) var monitoring = false
  @Published private(set) var checks: [CheckRecord] = []
  @Published private(set) var balances: [Account: Int] = [.checking: 428635, .savings: 1_285_000]
  @Published private(set) var activity = [
    Activity(
      account: .checking, title: "Juniper Coffee", symbol: "cup.and.saucer", cents: -675, date: .now
    ),
    Activity(
      account: .checking, title: "Mesa Market", symbol: "cart", cents: -8240,
      date: .now.addingTimeInterval(-86400)),
    Activity(
      account: .savings, title: "Interest earned", symbol: "leaf", cents: 1842,
      date: .now.addingTimeInterval(-172800)),
    Activity(
      account: .checking, title: "Direct deposit", symbol: "building.2", cents: 264000,
      date: .now.addingTimeInterval(-259200)),
  ]
  private var session = UUID()
  private var submitted = Set<UUID>()
  private var processing = false
  private var loginPending = false
  private var stateObserver: AnyCancellable?

  init() {
    monitor = BehavioralAnomalyViewModel(context: AnomalyLaunchOptions.makeDefaultContext())
    stateObserver = monitor.$state.sink { [weak self] state in
      guard let self, state == .running, self.loginPending else { return }
      self.loginPending = false
      let token = self.session
      Task { @MainActor in
        guard token == self.session, self.monitoring else { return }
        _ = await self.assess(.login)
      }
    }
  }
  func signIn() {
    guard !signedIn else { return }
    signedIn = true
    loginPending = true
    setMonitoring(true)
  }
  func signOut() {
    session = UUID()
    setMonitoring(false)
    checks = []
    signedIn = false
  }
  func setMonitoring(_ enabled: Bool) {
    guard signedIn, monitoring != enabled else { return }
    monitoring = enabled
    if enabled {
      monitor.start(userKey: "canyon-demo-alex")
    } else {
      loginPending = false
      monitor.stop()
    }
  }
  func assess(_ point: AnomalyCheckpoint) async -> CheckRecord? {
    guard signedIn else { return nil }
    let token = session
    let result = await monitor.assessNow(for: point)
    guard token == session, signedIn, !Task.isCancelled else { return nil }
    let record = CheckRecord(point: point, result: result)
    checks.insert(record, at: 0)
    checks = Array(checks.prefix(20))
    return record
  }

  enum Outcome {
    case posted(CheckRecord?)
    case challenge(CheckRecord)
    case rejected
  }

  /// The review sheet holds a fixed order during inference. Only post it once.
  func submit(_ order: BankOrder) async -> Outcome {
    guard signedIn, !processing, !submitted.contains(order.id), valid(order) else {
      return .rejected
    }
    processing = true
    defer { processing = false }
    var check: CheckRecord?
    if let point = order.action.checkpoint {
      guard let record = await assess(point) else { return .rejected }
      if record.result.shouldStepUp { return .challenge(record) }
      check = record
    }
    guard post(order) else { return .rejected }
    return .posted(check)
  }
  func verify(_ order: BankOrder, record: CheckRecord, success: Bool) -> Bool {
    guard signedIn, record.result.shouldStepUp, record.point == order.action.checkpoint,
      checks.contains(where: { $0.id == record.id }), !submitted.contains(order.id)
    else { return false }
    monitor.stepUpCompleted(success: success)
    return success && post(order)
  }
  func valid(_ order: BankOrder) -> Bool {
    order.cents > 0 && order.cents <= 999_999_999
      && (order.action == .deposit || order.cents <= balances[order.account, default: 0])
  }
  private func post(_ order: BankOrder) -> Bool {
    guard signedIn, valid(order), submitted.insert(order.id).inserted else { return false }
    func entry(_ account: Account, _ title: String, _ cents: Int) {
      balances[account, default: 0] += cents
      activity.insert(
        .init(
          account: account, title: title, symbol: order.action.symbol, cents: cents, date: .now),
        at: 0)
    }
    switch order.action {
    case .payment: entry(order.account, order.payee, -order.cents)
    case .deposit: entry(order.account, "Mobile check deposit", order.cents)
    case .transfer:
      entry(order.account, "To \(order.account.other.rawValue)", -order.cents)
      entry(order.account.other, "From \(order.account.rawValue)", order.cents)
    }
    return true
  }
}
