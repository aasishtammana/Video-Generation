import XCTest

/// Drives the `-autotest` run in the simulator: launches the app, accepts the photo
/// permission alert (which can't be pre-granted on recent simulators), then waits for
/// the app to finish rendering and quit.
final class AutoTestUITests: XCTestCase {
    func testRenderEveryStyle() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-autotest"]
        if let styles = ProcessInfo.processInfo.environment["AUTOTEST_STYLES"], !styles.isEmpty {
            app.launchEnvironment["AUTOTEST_STYLES"] = styles
        }
        app.launch()

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let labels = ["Allow Full Access", "Allow Access to All Photos", "Allow All Photos", "Allow", "OK"]
        var tapped = false
        let alertDeadline = Date().addingTimeInterval(25)
        while !tapped && Date() < alertDeadline {
            for label in labels {
                let button = springboard.buttons[label]
                if button.exists {
                    button.tap()
                    tapped = true
                    break
                }
            }
            if !tapped { Thread.sleep(forTimeInterval: 0.5) }
        }
        print("AUTOTEST-UI: permission alert tapped = \(tapped)")

        // iOS 18 may follow up with a confirmation sheet.
        let confirm = springboard.buttons["Allow Full Access"]
        if confirm.waitForExistence(timeout: 3) { confirm.tap() }

        let deadline = Date().addingTimeInterval(45 * 60)
        while app.state != .notRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 5)
        }
        print("AUTOTEST-UI: app state at end = \(app.state.rawValue)")
    }
}
