import XCTest
final class NavigationTests: XCTestCase {
    @MainActor func testFourTabs() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        for title in ["Today", "History", "Groups", "Profile"] {
            XCTAssertTrue(app.tabBars.buttons[title].exists)
            app.tabBars.buttons[title].tap()
        }
        app.tabBars.buttons["Today"].tap()
        app.buttons["View history"].tap()
        XCTAssertTrue(app.navigationBars["History"].exists)
    }
    @MainActor func testGoalOnboardingAndHonestMissingHistory() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Steps unavailable"].waitForExistence(timeout: 5))
        app.buttons["Choose goal & home timezone"].tap()
        let input = app.textFields["goalInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, "10000")
        app.buttons["5,000"].tap()
        for (label, value) in [("15,000", "15000"), ("20,000", "20000"), ("30,000", "30000")] {
            app.buttons[label].tap()
            XCTAssertEqual(input.value as? String, value)
        }
        app.buttons["Custom"].tap()
        input.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + "17500")
        XCTAssertEqual(input.value as? String, "17500")
        app.buttons["saveGoal"].tap()
        XCTAssertTrue(app.buttons["Edit personal goal"].waitForExistence(timeout: 5))
        app.buttons["Edit personal goal"].tap()
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, "17500")
        app.buttons["saveGoal"].tap()
        app.tabBars.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["No data"].firstMatch.exists)
    }
}
