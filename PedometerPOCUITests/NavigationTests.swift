import XCTest
final class NavigationTests: XCTestCase {
    @MainActor func testImportAndCreateGroupEntryPoints() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        app.tabBars.buttons["History"].tap()
        app.buttons["All"].tap()
        XCTAssertTrue(app.staticTexts["All saved history"].exists)
        app.buttons["Import history"].tap()
        XCTAssertTrue(app.buttons["Choose CSV file"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Recover phone history"].exists)
        app.buttons["Done"].tap()
        app.tabBars.buttons["Groups"].tap()
        XCTAssertTrue(app.buttons["createGroup"].exists)
        XCTAssertTrue(app.buttons["Join with a code"].exists)
        app.buttons["createGroup"].tap()
        XCTAssertTrue(app.navigationBars["Profile & account"].waitForExistence(timeout: 5))
    }
    @MainActor func testFourTabs() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        for title in ["Today", "History", "Groups", "Settings"] {
            XCTAssertTrue(app.tabBars.buttons[title].exists)
            app.tabBars.buttons[title].tap()
        }
        app.tabBars.buttons["Today"].tap()
        XCTAssertFalse(app.buttons["View history"].exists)
        app.tabBars.buttons["History"].tap()
        XCTAssertTrue(app.navigationBars["History"].exists)
    }
    @MainActor func testGoalOnboardingAndHonestMissingHistory() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Steps unavailable"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Edit personal goal"].exists)
        XCTAssertFalse(app.buttons["Daily goal"].exists)
        XCTAssertFalse(app.buttons["Refresh steps"].exists)
        XCTAssertFalse(app.staticTexts["This iPhone only"].exists)
        app.tabBars.buttons["Settings"].tap()
        app.buttons["homeTimezone"].tap()
        app.buttons["Choose home time zone"].tap()
        let search = app.searchFields["Search city or time zone"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("London")
        app.buttons["timezone-Europe/London"].tap()
        XCTAssertTrue(app.staticTexts["London"].waitForExistence(timeout: 5))
        app.navigationBars.buttons["Settings"].tap()
        app.buttons["Daily goal"].tap()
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
        XCTAssertTrue(app.buttons["Daily goal"].waitForExistence(timeout: 5))
        app.buttons["Daily goal"].tap()
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, "17500")
        app.buttons["saveGoal"].tap()
        app.buttons["homeTimezone"].tap()
        XCTAssertTrue(app.staticTexts["London"].exists)
        XCTAssertFalse(app.buttons["Choose home time zone"].exists)
        app.tabBars.buttons["History"].tap()
        XCTAssertTrue(app.staticTexts["No data"].firstMatch.exists)
    }
}
