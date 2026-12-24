import XCTest

final class BankingProjectUITests: XCTestCase {
  @MainActor func testBankingSession() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launch()
    func tap(_ element: XCUIElement) {
      XCTAssertTrue(element.waitForExistence(timeout: 10), element.description)
      element.tap()
    }
    tap(app.buttons["signOn"])
    XCTAssertTrue(app.staticTexts["Account summary"].waitForExistence(timeout: 5))
    for tab in ["Bill Pay", "Transfer", "Deposit"] {
      tap(app.tabBars.buttons[tab])
      if tab == "Deposit" {
        tap(app.buttons["Add front"])
        tap(app.buttons["Add back"])
      }
      let field = app.textFields["amount"]
      tap(field)
      field.typeText("12")
      if app.buttons["Done"].isHittable { app.buttons["Done"].tap() }
      tap(app.buttons["review"])
      if tab == "Bill Pay" {
        tap(app.buttons["Cancel"])
        tap(app.buttons["review"])
      }
      tap(app.buttons["confirmOrder"])
      XCTAssertTrue(app.staticTexts["receipt"].waitForExistence(timeout: 20))
      tap(app.buttons["Back to accounts"])
    }
    tap(app.tabBars.buttons["Menu"])
    tap(app.buttons["monitorMenu"])
    XCTAssertTrue(app.buttons["Stop monitoring"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["Payment"].exists)
    XCTAssertTrue(app.staticTexts["Transfer"].exists)
    tap(app.buttons["Stop monitoring"])
    tap(app.buttons["Start monitoring"])
    tap(app.navigationBars.buttons.element(boundBy: 0))
    tap(app.buttons["Sign off"])
    XCTAssertTrue(app.buttons["signOn"].waitForExistence(timeout: 5))
  }
}
