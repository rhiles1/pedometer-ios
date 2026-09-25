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
        // Preset provides a deterministic value without keyboard locale assumptions.
        app.buttons["5,000"].tap()
        app.buttons["saveGoal"].tap()
        XCTAssertTrue(app.buttons["Edit personal goal"].waitForExistence(timeout: 5))
        app.tabBars.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["No data"].firstMatch.exists)
    }
}
