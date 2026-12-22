import XCTest

/// Common helpers for MigraLog UI tests.
enum UITestHelpers {

    /// Default timeout for waiting on elements.
    static let defaultTimeout: TimeInterval = 5

    /// Short pause after navigation transitions.
    static let animationWait: TimeInterval = 0.5

    // MARK: - App Launch Configurations

    /// Launch the app with a clean (reset) database and onboarding not completed.
    static func launchFreshApp(in testCase: UITestCase) -> XCUIApplication {
        launch(arguments: ["--uitesting", "--reset-database"], in: testCase)
    }

    /// Launch the app with a clean database and onboarding already completed.
    static func launchCleanDashboard(in testCase: UITestCase) -> XCUIApplication {
        launch(arguments: ["--uitesting", "--reset-database", "--skip-onboarding"], in: testCase)
    }

    /// Launch the app with fixture data loaded and onboarding completed.
    static func launchWithFixtures(in testCase: UITestCase) -> XCUIApplication {
        launch(arguments: ["--uitesting", "--load-fixtures"], in: testCase)
    }

    private static func launch(arguments: [String], in testCase: UITestCase) -> XCUIApplication {
        dismissLingeringSystemAlerts()
        let app = XCUIApplication()
        app.launchArguments = arguments
        launch(app, in: testCase)
        return app
    }

    /// `app.launch()`, retried once if xcodebuild stalls underneath it.
    ///
    /// Under `xcodebuild test`, launching goes through xcodebuild itself: it
    /// first kills the instance the previous test left running, then starts
    /// the new one, and XCTest gives each step 60s. On the GitHub macOS runner
    /// xcodebuild's main thread occasionally goes silent for over a minute
    /// right after a test finishes (2026-09-11 and 2026-10-28 nightlies, #632
    /// and #641): the simulator, the app and the test runner all kept going,
    /// the runner just never got an answer and failed the next test's setUp
    /// with "Failed to terminate com.eff3.migralog". Pausing xcodebuild with
    /// SIGSTOP reproduces it exactly; nothing in the app or the test is
    /// involved.
    ///
    /// Those two timeouts, and only those, are intercepted on the first
    /// attempt and the launch is tried again. This is not a blanket test
    /// retry: any other launch issue, or a second stall, fails the test as
    /// usual, and the stall is still written to the result bundle as an
    /// expected failure plus an activity, so it stays visible in the
    /// nightly's xcresult.
    ///
    /// The interception has to happen in `UITestCase.record(_:)`: XCTest
    /// interrupts the test the moment a launch failure is recorded, whatever
    /// `continueAfterFailure` says, and `XCTExpectFailure` does not stop
    /// that (verified against the reproduction).
    static func launch(_ app: XCUIApplication, in testCase: UITestCase) {
        testCase.interceptedLaunchStall = nil
        testCase.interceptLaunchStall = true
        app.launch()
        testCase.interceptLaunchStall = false

        guard let stall = testCase.interceptedLaunchStall else { return }
        XCTContext.runActivity(named: "xcodebuild stall: \(stall.compactDescription)") { activity in
            activity.add(XCTAttachment(string: stall.detailedDescription ?? stall.compactDescription))
        }
        // Recorded as an expected failure so the stall shows in the results
        // list, not just in the activity log. An expected failure still
        // interrupts a test whose `continueAfterFailure` is false, so lift
        // the flag for just this line.
        let continueAfterFailure = testCase.continueAfterFailure
        testCase.continueAfterFailure = true
        XCTExpectFailure("xcodebuild did not answer the launch request within 60s; the launch was retried") {
            XCTFail(stall.compactDescription)
        }
        testCase.continueAfterFailure = continueAfterFailure
        XCTContext.runActivity(named: "Retry launch after xcodebuild stall") { _ in
            app.launch()
        }
    }

    /// Whether `issue` is a launch timing out on xcodebuild rather than on
    /// the app: the only two ways that happens, as XCUIAutomation words them.
    static func isXcodebuildStall(_ issue: XCTIssue) -> Bool {
        let text = issue.compactDescription
        return text.contains("Failed to terminate")
            || text.contains("Timed out while launching application via Xcode")
    }

    /// Answer any system permission alert a previous test left on screen.
    ///
    /// System alerts belong to springboard, so they survive the app relaunch
    /// between tests, and an unanswered one silently swallows every tap of
    /// every later test while element queries keep passing. The 2026-08-17
    /// nightly lost its last 15 tests this way: testCachedPermissionsNoDialogs
    /// tapped "Allow While Using App" while the location alert was still
    /// sliding in, the tap missed, the test still passed (the dashboard renders
    /// behind the alert), and the orphaned alert sank everything after it.
    ///
    /// This is the safety net that stops one missed dialog from cascading; the
    /// tests that spawn dialogs still answer them at the source. `exists` is a
    /// single springboard snapshot with no wait, so it costs nothing when the
    /// screen is clear.
    static func dismissLingeringSystemAlerts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // Prefer the accepting button so a stale alert leaves the same
        // permission state the spawning test intended.
        let preferredLabels = ["Allow While Using App", "Allow", "OK"]
        for _ in 0..<3 {
            let alert = springboard.alerts.firstMatch
            guard alert.exists else { return }
            let button = preferredLabels.lazy
                .map { alert.buttons[$0] }
                .first { $0.exists } ?? alert.buttons.firstMatch
            guard button.exists else { return }
            button.tap()
            _ = alert.waitForNonExistence(timeout: 2)
        }
    }

    // MARK: - Dashboard Detection

    /// Returns the dashboard title element. In SwiftUI, `.navigationTitle("MigraLog")`
    /// renders as a staticText inside the navigation bar, not as a standalone staticText
    /// with an accessibilityIdentifier.
    static func dashboardTitle(in app: XCUIApplication) -> XCUIElement {
        return app.navigationBars.staticTexts["MigraLog"]
    }

    /// Wait for the dashboard screen to be visible.
    ///
    /// Reaching the dashboard is a launch/onboarding-scale settle, not an
    /// in-screen wait: on a loaded CI runner it can exceed the default 5s
    /// (#603, the 2026-07-21 nightly where the whole suite ran ~1.5x slower),
    /// so allow the same 15s window navigation settles use. Costs nothing
    /// when the app is fast — the wait returns as soon as the title appears.
    @discardableResult
    static func waitForDashboard(in app: XCUIApplication, timeout: TimeInterval = 15) -> XCUIElement {
        let title = dashboardTitle(in: app)
        waitForElement(title, timeout: timeout)
        return title
    }

    // MARK: - Element Waiting

    /// Wait for an element to exist within a timeout. Returns the element.
    @discardableResult
    static func waitForElement(
        _ element: XCUIElement,
        timeout: TimeInterval = defaultTimeout,
        file: StaticString = #file,
        line: UInt = #line
    ) -> XCUIElement {
        let exists = element.waitForExistence(timeout: timeout)
        XCTAssertTrue(exists, "Element \(element) did not appear within \(timeout)s", file: file, line: line)
        return element
    }

    /// Wait for an element to disappear within a timeout.
    static func waitForElementToDisappear(
        _ element: XCUIElement,
        timeout: TimeInterval = defaultTimeout,
        file: StaticString = #file,
        line: UInt = #line
    ) {
        let predicate = NSPredicate(format: "exists == false")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        let result = XCTWaiter.wait(for: [expectation], timeout: timeout)
        XCTAssertEqual(result, .completed, "Element \(element) did not disappear within \(timeout)s", file: file, line: line)
    }

    /// Wait for an element to become hittable (visible and interactable).
    ///
    /// Polls existence + a non-empty frame before querying `isHittable`. Right after
    /// launch the dashboard's root `GeometryReader` can briefly report a zero size,
    /// giving its children an empty frame; querying `isHittable` in that window raises
    /// "Activation point invalid / no suggested hit points based on element frame" and
    /// fails the wait even though the element settles a moment later. Guarding on the
    /// frame skips that transient and waits it out instead of failing on it.
    @discardableResult
    static func waitForHittable(
        _ element: XCUIElement,
        timeout: TimeInterval = defaultTimeout,
        file: StaticString = #file,
        line: UInt = #line
    ) -> XCUIElement {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists && !element.frame.isEmpty && element.isHittable {
                return element
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTFail("Element \(element) did not become hittable within \(timeout)s", file: file, line: line)
        return element
    }

    // MARK: - Navigation

    /// The tab identifiers for the main tab bar.
    enum Tab: String {
        case dashboard = "Dashboard"
        case episodes = "Episodes"
        case medications = "Medications"
        case trends = "Trends"
    }

    /// Navigate to a specific tab in the tab bar.
    ///
    /// The tab bar is always present, so a tab button that is not yet hittable means the
    /// app has not reached idle (e.g. the screen we're leaving is still reloading). On a
    /// loaded CI runner that settle can exceed the default 5s window, so we wait longer
    /// here rather than fail a navigation that would otherwise succeed.
    ///
    /// Under reload churn SwiftUI's `TabView` can also drop a tap-initiated tab switch:
    /// the tapped tab highlights, then an in-flight render re-applies the stale selection
    /// binding and the bar snaps back to the previous tab (#488 — visible in the nightly
    /// screen recording). Verify the selection stuck and retap if it reverted.
    static func navigateTo(
        tab: Tab,
        in app: XCUIApplication,
        file: StaticString = #file,
        line: UInt = #line
    ) {
        let tabButton = app.tabBars.buttons[tab.rawValue]
        let maxAttempts = 3
        for _ in 0..<maxAttempts {
            waitForHittable(tabButton, timeout: 15, file: file, line: line)
            tabButton.tap()
            Thread.sleep(forTimeInterval: animationWait)
            // 8s not 3s: under heavy runner load `isSelected` can lag the tap by
            // several seconds without the selection having reverted (#603); a
            // premature retap burns an attempt on a switch that already landed.
            if waitForSelected(tabButton, timeout: 8) {
                return
            }
        }
        XCTFail(
            "Tab \(tab.rawValue) did not stay selected after \(maxAttempts) taps (selection reverted)",
            file: file,
            line: line
        )
    }

    /// Select a segment of a segmented picker, verifying the selection stuck
    /// and retapping if it didn't.
    ///
    /// Same dropped-tap class as `navigateTo`: on a loaded runner the first
    /// tap can land while the screen is still laying out and be swallowed
    /// (2026-10-31 PR gate on #642: "Insights" was tapped on the Trends
    /// screen, "Calendar" stayed selected, and the time-range selector the
    /// test then waited for never appeared). `isSelected` is checked rather
    /// than a destination element because a segment switch is the one
    /// state change the tap is responsible for.
    static func selectSegment(
        _ segment: XCUIElement,
        maxAttempts: Int = 3,
        file: StaticString = #file,
        line: UInt = #line
    ) {
        waitForHittable(segment, timeout: 15, file: file, line: line)
        for _ in 0..<maxAttempts {
            segment.tap()
            Thread.sleep(forTimeInterval: animationWait)
            if waitForSelected(segment, timeout: 8) {
                return
            }
        }
        XCTFail(
            "Segment \(segment) did not become selected after \(maxAttempts) taps",
            file: file,
            line: line
        )
    }

    /// Poll until the element reports `isSelected`. Returns whether it became selected.
    private static func waitForSelected(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists && element.isSelected {
                return true
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return false
    }

    /// Open the app's Settings screen from the dashboard gear button, verifying
    /// the screen actually appeared and retapping if it didn't.
    ///
    /// A bare gear tap can be stolen by a system notification banner dropping
    /// over the top-right corner: the 2026-07-31 dispatched nightly's fresh
    /// simulator posted its one-shot "Apple Intelligence & Siri" banner just as
    /// testHighContrastElements tapped the gear, the tap deep-linked into the
    /// system Settings app, and the test scrolled the dashboard looking for the
    /// theme options. That steal backgrounds the app, so unlike tapToPresent
    /// this loop re-activates it before retapping; the banner is one-shot, so
    /// the retry recovers.
    static func openSettings(
        in app: XCUIApplication,
        file: StaticString = #file,
        line: UInt = #line
    ) {
        let gear = app.buttons["settings-button"]
        let settingsTitle = app.navigationBars.staticTexts["Settings"]
        waitForHittable(gear, timeout: 15, file: file, line: line)
        let maxAttempts = 3
        for _ in 0..<maxAttempts {
            if app.state != .runningForeground {
                app.activate()
                Thread.sleep(forTimeInterval: animationWait)
            }
            if gear.isHittable {
                gear.tap()
                Thread.sleep(forTimeInterval: animationWait)
            }
            if settingsTitle.waitForExistence(timeout: defaultTimeout) {
                return
            }
        }
        XCTFail("Settings screen did not appear after \(maxAttempts) attempts",
                file: file, line: line)
    }

    /// Tap a button that presents a sheet/screen and wait for an element on that
    /// destination to appear, retapping if it doesn't.
    ///
    /// The trigger flips a SwiftUI presentation binding (e.g. `showNewEpisode`)
    /// rather than performing navigation directly. Under reload churn that tap can
    /// be dropped — the binding never flips, the sheet never presents, and the
    /// destination element never appears, failing an otherwise-valid flow within
    /// the default 5s window (#580 nightly; same dropped-tap class as #488). Retap
    /// only while the trigger is still hittable: once the sheet is up the trigger
    /// is covered, so a slow-rendering destination is waited out instead of
    /// double-presented.
    static func tapToPresent(
        _ trigger: XCUIElement,
        expecting destination: XCUIElement,
        maxAttempts: Int = 3,
        file: StaticString = #file,
        line: UInt = #line
    ) {
        waitForHittable(trigger, timeout: 15, file: file, line: line)
        for _ in 0..<maxAttempts {
            // A covered trigger means a prior tap already presented the sheet; just
            // keep waiting for the destination rather than tapping the backdrop.
            if trigger.isHittable {
                trigger.tap()
                Thread.sleep(forTimeInterval: animationWait)
            }
            if destination.waitForExistence(timeout: defaultTimeout) {
                return
            }
        }
        XCTFail(
            "Destination \(destination) did not appear after \(maxAttempts) taps on \(trigger)",
            file: file,
            line: line
        )
    }

    // MARK: - Flexible Element Finding

    /// Find an element by accessibility identifier across multiple element types.
    /// In SwiftUI, elements can render as different types (buttons, otherElements, etc.)
    /// depending on context (e.g., NavigationLink renders as a button).
    static func findElement(
        _ identifier: String,
        in app: XCUIApplication,
        timeout: TimeInterval = defaultTimeout
    ) -> XCUIElement {
        // Try otherElements first (most common for container views)
        let other = app.otherElements[identifier]
        if other.waitForExistence(timeout: 1) {
            return other
        }
        // Try buttons (NavigationLinks, Buttons)
        let button = app.buttons[identifier]
        if button.waitForExistence(timeout: 1) {
            return button
        }
        // Try cells
        let cell = app.cells[identifier]
        if cell.waitForExistence(timeout: 1) {
            return cell
        }
        // Try static texts
        let text = app.staticTexts[identifier]
        if text.waitForExistence(timeout: 1) {
            return text
        }
        // Fallback: return the otherElements query (will fail on assertion)
        return other
    }

    // MARK: - Scrolling

    /// Scroll down in a scroll view until the target element is visible.
    static func scrollToElement(
        _ element: XCUIElement,
        in scrollView: XCUIElement,
        maxScrolls: Int = 10,
        file: StaticString = #file,
        line: UInt = #line
    ) {
        // Swiping a container that hasn't rendered yet crashes the whole test with an
        // unresolvable query error (#488); assert existence first for a clear failure.
        if !element.isHittable {
            XCTAssertTrue(
                scrollView.waitForExistence(timeout: defaultTimeout),
                "Scroll container \(scrollView) does not exist",
                file: file,
                line: line
            )
        }
        var scrollCount = 0
        while !element.isHittable && scrollCount < maxScrolls {
            scrollView.swipeUp()
            scrollCount += 1
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(element.exists, "Could not scroll to element \(element) after \(maxScrolls) swipes", file: file, line: line)
    }

    /// Scroll up to find an element.
    static func scrollUpToElement(
        _ element: XCUIElement,
        in scrollView: XCUIElement,
        maxScrolls: Int = 10,
        file: StaticString = #file,
        line: UInt = #line
    ) {
        var scrollCount = 0
        while !element.isHittable && scrollCount < maxScrolls {
            scrollView.swipeDown()
            scrollCount += 1
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(element.exists, "Could not scroll up to element \(element) after \(maxScrolls) swipes", file: file, line: line)
    }

    // MARK: - Onboarding

    /// Complete the onboarding flow by tapping through all steps, verifying each
    /// page actually advanced. Handles system permission dialogs by accepting them.
    static func completeOnboarding(
        in app: XCUIApplication,
        file: StaticString = #file,
        line: UInt = #line
    ) {
        let continueButton = app.buttons["Continue"]

        // Step 1: Welcome screen -> Medical Disclaimer
        advanceOnboarding(
            in: app,
            tapping: continueButton,
            until: app.staticTexts["Medical Disclaimer"],
            file: file, line: line
        )

        // Step 2: Medical Disclaimer -> Notification Permissions
        advanceOnboarding(
            in: app,
            tapping: continueButton,
            until: app.staticTexts["Notification Permissions"],
            file: file, line: line
        )

        // Step 3: Notification Permissions -> Location Services. The step awaits
        // the notification (and possibly Critical Alerts) dialog before advancing.
        advanceOnboarding(
            in: app,
            tapping: continueButton,
            until: app.buttons["Finish Setup"],
            answering: ["Allow", "Allow"],
            file: file, line: line
        )

        // Step 4: Finish Setup -> Dashboard, answering the location dialog.
        advanceOnboarding(
            in: app,
            tapping: app.buttons["Finish Setup"],
            until: dashboardTitle(in: app),
            answering: ["Allow While Using App"],
            timeout: 15,
            file: file, line: line
        )
    }

    /// Tap an onboarding button and wait for the next page's `destination` to
    /// become hittable, retapping if the page didn't advance.
    ///
    /// The pager advances by flipping `currentStep` under animation, and on a
    /// loaded runner a tap can be dropped or land on the outgoing step's
    /// Continue button as it fades out. The 2026-11-20 nightly (#648) stalled
    /// on a page this way: the old flow never checked that a step advanced, so
    /// it skipped the then-optional Finish Setup and only failed 15s later
    /// waiting for the dashboard. Off-screen pager pages can stay in the
    /// accessibility tree, so "advanced" means hittable, not merely present.
    /// Permission alerts raised by the tap are answered before checking, since
    /// the notification step doesn't advance until its alert is answered.
    static func advanceOnboarding(
        in app: XCUIApplication,
        tapping trigger: XCUIElement,
        until destination: XCUIElement,
        answering alertButtons: [String] = [],
        timeout: TimeInterval = defaultTimeout,
        maxAttempts: Int = 3,
        file: StaticString = #file,
        line: UInt = #line
    ) {
        for _ in 0..<maxAttempts {
            if pollHittable(trigger, timeout: defaultTimeout) {
                trigger.tap()
                Thread.sleep(forTimeInterval: animationWait)
            }
            for label in alertButtons {
                handleSystemAlert(in: app, buttonLabel: label)
            }
            if pollHittable(destination, timeout: timeout) {
                return
            }
        }
        XCTFail(
            "Onboarding did not reach \(destination) after \(maxAttempts) taps on \(trigger)",
            file: file,
            line: line
        )
    }

    /// Non-failing form of `waitForHittable`: true once the element is hittable.
    private static func pollHittable(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists && !element.frame.isEmpty && element.isHittable {
                return true
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return false
    }

    /// Attempt to handle a system alert by tapping the specified button.
    ///
    /// System alerts live in springboard, not the app under test, so they persist
    /// across app relaunches until answered — a dialog one test leaves up silently
    /// blocks every later test's taps while all element queries still pass.
    ///
    /// The tap is verified: a tap delivered while the alert is still animating
    /// in can land on the scrim and leave the alert up (2026-08-17 nightly, see
    /// `dismissLingeringSystemAlerts`), so re-tap until the button is gone.
    static func handleSystemAlert(in app: XCUIApplication, buttonLabel: String, timeout: TimeInterval = 2) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alertButton = springboard.buttons[buttonLabel]
        guard alertButton.waitForExistence(timeout: timeout) else { return }
        for _ in 0..<3 {
            alertButton.tap()
            if alertButton.waitForNonExistence(timeout: 2) { break }
        }
        Thread.sleep(forTimeInterval: animationWait)
    }

    // MARK: - Date Helpers

    /// Returns today's date formatted as YYYY-MM-DD for calendar testIDs.
    static var todayDateString: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: Date())
    }

    /// Returns yesterday's date formatted as YYYY-MM-DD.
    static var yesterdayDateString: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        return formatter.string(from: yesterday)
    }

    /// Returns a date N days ago formatted as YYYY-MM-DD.
    static func dateStringDaysAgo(_ days: Int) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let date = Calendar.current.date(byAdding: .day, value: -days, to: Date())!
        return formatter.string(from: date)
    }
}

/// Base class for the UI tests. Exists so `UITestHelpers.launch` can survive
/// an xcodebuild stall: a launch failure interrupts the test as soon as it is
/// recorded, so the one failure that means "xcodebuild did not answer" has to
/// be caught here, before XCTest sees it. Everything else is recorded as
/// normal.
class UITestCase: XCTestCase {
    /// Set by `UITestHelpers.launch` around the first launch attempt only.
    var interceptLaunchStall = false
    /// The intercepted issue, for `UITestHelpers.launch` to report and retry.
    var interceptedLaunchStall: XCTIssue?

    override func record(_ issue: XCTIssue) {
        if interceptLaunchStall, interceptedLaunchStall == nil, UITestHelpers.isXcodebuildStall(issue) {
            interceptedLaunchStall = issue
            return
        }
        super.record(issue)
    }
}
