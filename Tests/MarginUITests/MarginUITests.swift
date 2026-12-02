import XCTest

/// End-to-end smoke test against live nature.com with an open-access article
/// (AlphaFold, Nature 596, 583–589, 2021, CC BY). Screenshots are kept in the result bundle.
final class MarginUITests: XCTestCase {
    private let doi = "10.1038/s41586-021-03819-2"
    /// "Saved session: N cookies" with N > 0, whether SwiftUI exposes it as label or value.
    private static let cookieCount = NSPredicate(format: "label MATCHES %@ OR value MATCHES %@",
                                                 "(.*[^0-9])?[1-9][0-9]* cookies.*", "(.*[^0-9])?[1-9][0-9]* cookies.*")
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testReadHighlightCollectAndListen() throws {
        // Latest feed
        XCTAssertTrue(app.tabBars.buttons["Latest"].waitForExistence(timeout: 20))
        _ = app.cells.firstMatch.waitForExistence(timeout: 20)
        shot("01-latest")

        // Open the article by DOI from the Search tab
        app.tabBars.buttons["Search"].tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(doi + "\n")

        // Reader renders the extracted article
        let title = app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "protein structure prediction")).firstMatch
        if !title.waitForExistence(timeout: 90) {
            shot("02-reader-failed")
            print("UI-TREE-BEGIN\n\(app.debugDescription)\nUI-TREE-END")
            XCTFail("Article title did not render")
        }
        sleep(2)
        shot("02-reader")

        // Highlight: long-press a word in the body, then tap a colour in the glass bar
        let paragraph = app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "Proteins are essential to life")).firstMatch
        let target = paragraph.exists ? paragraph : app.webViews.staticTexts.element(boundBy: 8)
        target.press(forDuration: 1.2)
        let yellow = app.buttons["Highlight Yellow"]
        XCTAssertTrue(yellow.waitForExistence(timeout: 10), "Highlight bar did not appear after selecting text")
        shot("03-selection")
        yellow.tap()
        sleep(1)
        shot("04-highlighted")

        // Listen (on-device voice)
        app.buttons["Listen"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 20), "Player did not start")
        sleep(3)
        shot("05-listening")
        app.buttons["Pause"].tap()

        // Library collects the highlighted article and the highlight
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "protein structure")).firstMatch.waitForExistence(timeout: 10))
        shot("06-library-articles")
        app.buttons["Highlights"].tap()
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 10), "No highlight in the Library")
        shot("07-library-highlights")

        // Account and listening settings
        app.tabBars.buttons["Account"].tap()
        XCTAssertTrue(app.staticTexts["nature.com"].waitForExistence(timeout: 10) || app.staticTexts["NATURE.COM"].exists)
        shot("08-account")
        app.buttons["Listening"].tap()
        XCTAssertTrue(app.navigationBars["Listening"].waitForExistence(timeout: 10))
        shot("09-listening-settings")
    }

    /// Cookies captured from nature.com survive a full app restart (Keychain vault),
    /// and the sign-in sheet reaches nature.com's real sign-in page.
    func testSessionSurvivesRelaunchAndSignInLoads() throws {
        // Visit nature.com once so it sets cookies.
        XCTAssertTrue(app.tabBars.buttons["Search"].waitForExistence(timeout: 20))
        app.tabBars.buttons["Search"].tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(doi + "\n")
        // Wait until the session holds nature.com cookies (no query into the large article web view).
        app.tabBars.buttons["Account"].tap()
        let before = app.descendants(matching: .any).matching(Self.cookieCount).firstMatch
        XCTAssertTrue(before.waitForExistence(timeout: 90), "nature.com set no cookies")
        print("SESSION-BEFORE-RELAUNCH: \(before.label) \(before.value ?? "")")
        sleep(3)   // cookie snapshot is debounced by 1 s

        app.terminate()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Account"].waitForExistence(timeout: 20))
        app.tabBars.buttons["Account"].tap()
        let saved = app.descendants(matching: .any).matching(Self.cookieCount).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 15), "No saved session after relaunch")
        print("SESSION-AFTER-RELAUNCH: \(saved.label) \(saved.value ?? "")")
        shot("10-account-after-relaunch")

        let signIn = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "Sign in")).firstMatch
        XCTAssertTrue(signIn.waitForExistence(timeout: 5))
        signIn.tap()
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 20))
        sleep(12)
        let texts = web.staticTexts.allElementsBoundByIndex.prefix(40).map(\.label).filter { !$0.isEmpty }
        print("SIGNIN-PAGE: \(app.navigationBars.firstMatch.identifier) | \(texts.joined(separator: " | "))")
        shot("11-sign-in")
        XCTAssertFalse(texts.isEmpty, "Sign-in page showed no content")
        app.buttons["Done"].tap()
    }
}
