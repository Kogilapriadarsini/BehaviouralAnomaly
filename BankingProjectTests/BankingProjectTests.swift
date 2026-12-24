import WFBehaviouralAnomaly
import XCTest

@testable import BankingProject

final class BankingProjectTests: XCTestCase {
  @MainActor func testCurrencyParsing() async {
    XCTAssertEqual(BankOrder.parse("23.04"), 2304)
    XCTAssertEqual(BankOrder.parse("23,9"), 2390)
    for bad in ["0", "-2", "1.001", "1,000.34", "", "2e3"] { XCTAssertNil(BankOrder.parse(bad)) }
  }
  @MainActor func testBalancesAndCheckpoints() async {
    let bank = DemoBank()
    bank.signIn()
    defer { bank.signOut() }
    XCTAssertTrue(bank.monitoring)
    let bill = BankOrder(action: .payment, account: .checking, cents: 1099, payee: "Mesa Water")
    guard case .posted(let record) = await bank.submit(bill) else { return XCTFail() }
    XCTAssertEqual(record?.point.rawValue, "payment")
    XCTAssertEqual(bank.balances[.checking], 427536)
    guard case .rejected = await bank.submit(bill) else { return XCTFail() }
    XCTAssertEqual(bank.balances[.checking], 427536)
    let transfer = BankOrder(action: .transfer, account: .checking, cents: 12000, payee: "")
    guard case .posted(let transferRecord) = await bank.submit(transfer) else { return XCTFail() }
    XCTAssertEqual(transferRecord?.point.rawValue, "transfer")
    XCTAssertEqual(bank.balances[.checking], 415536)
    XCTAssertEqual(bank.balances[.savings], 1_297_000)
    let deposit = BankOrder(action: .deposit, account: .checking, cents: 5000, payee: "")
    guard case .posted(nil) = await bank.submit(deposit) else { return XCTFail() }
    XCTAssertEqual(bank.balances[.checking], 420536)
  }
  @MainActor func testOverdraftAndLogout() async {
    let bank = DemoBank()
    bank.signIn()
    let balances = bank.balances
    let tooMuch = BankOrder(action: .transfer, account: .checking, cents: 999999, payee: "")
    guard case .rejected = await bank.submit(tooMuch) else { return XCTFail() }
    XCTAssertEqual(bank.balances, balances)
    bank.signOut()
    XCTAssertFalse(bank.monitoring)
    XCTAssertTrue(bank.checks.isEmpty)
    guard
      case .rejected = await bank.submit(
        .init(action: .payment, account: .checking, cents: 10, payee: "Demo"))
    else { return XCTFail() }
    XCTAssertEqual(bank.balances, balances)
  }
}
