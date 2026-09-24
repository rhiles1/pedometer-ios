import XCTest
final class NavigationTests: XCTestCase {
    @MainActor func testFourTabs() {
        let app = XCUIApplication()
        app.launch()
        for title in ["Today", "History", "Groups", "Profile"] {
            XCTAssertTrue(app.tabBars.buttons[title].exists)
            app.tabBars.buttons[title].tap()
        }
    }
}
