import XCTest

final class CustomerLoginTests: XCTestCase {
  func testProtectedAPIRequiresASession() {
    let app = XCUIApplication()
    app.launch()
    app.buttons["Call the protected API"].tap()
    XCTAssertTrue(
      app.staticTexts["Request did not complete. Check your connection and access, then try again."]
        .waitForExistence(timeout: 5))
    app.buttons["Sign out"].tap()
    XCTAssertTrue(app.staticTexts["Signed out."].waitForExistence(timeout: 5))
  }
}
