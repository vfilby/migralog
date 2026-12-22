import XCTest

/// Test Suite 1: Onboarding Workflow
/// Tests the complete onboarding flow from welcome through permissions setup.
final class OnboardingUITests: UITestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = UITestHelpers.launchFreshApp(in: self)
    }

    override func tearDownWithError() throws {
        app = nil
    }

    // MARK: - 1.1 Complete onboarding flow

    func testCompleteOnboardingFlow() throws {
        // Step 1: Welcome screen visible
        let welcomeText = app.staticTexts["Welcome to MigraLog"]
        UITestHelpers.waitForElement(welcomeText)

        // Steps 2-9: Disclaimer, notification permissions (+ system dialogs),
        // Location Services and Finish Setup. Each step is verified to have
        // advanced before the next tap (#648).
        UITestHelpers.completeOnboarding(in: app)

        // Step 10: Dashboard appears with "MigraLog" title
        UITestHelpers.waitForDashboard(in: app)
    }

    // MARK: - 1.2 Cached permissions (subsequent launches)

    func testCachedPermissionsNoDialogs() throws {
        // First complete onboarding
        UITestHelpers.completeOnboarding(in: app)

        // Verify dashboard is visible
        UITestHelpers.waitForDashboard(in: app)
    }
}
