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
        app.launchArguments += ["-MarginUITesting"]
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

    /// The sign-in sheet reaches nature.com's real sign-in page, and the cookies it
    /// leaves behind survive a full app restart (Keychain vault). No article is opened,
    /// so UI queries stay fast on slow simulators.
    func testSignInLoadsAndSessionSurvivesRelaunch() throws {
        XCTAssertTrue(app.tabBars.buttons["Account"].waitForExistence(timeout: 20))
        app.tabBars.buttons["Account"].tap()

        let signIn = app.buttons["account.signIn"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 10))
        signIn.tap()
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 20))
        // The sheet title shows the page host: the Springer Nature sign-in service.
        let host = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "springernature.com")).firstMatch
        XCTAssertTrue(host.waitForExistence(timeout: 45), "Sign-in sheet did not reach the Springer Nature sign-in page")
        sleep(5)
        let texts = web.staticTexts.allElementsBoundByIndex.prefix(25).map(\.label).filter { !$0.isEmpty }
        print("SIGNIN-PAGE: \(texts.joined(separator: " | "))")
        shot("10-sign-in")
        XCTAssertFalse(texts.isEmpty, "Sign-in page showed no content")
        app.buttons["Done"].tap()

        let before = app.staticTexts.matching(Self.cookieCount).firstMatch
        XCTAssertTrue(before.waitForExistence(timeout: 30), "nature.com set no cookies")
        sleep(3)   // cookie snapshot is debounced by 1 s

        app.terminate()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Account"].waitForExistence(timeout: 20))
        app.tabBars.buttons["Account"].tap()
        let saved = app.staticTexts.matching(Self.cookieCount).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 15), "No saved session after relaunch")
        print("SESSION-AFTER-RELAUNCH: \(saved.label) \(saved.value ?? "")")
        shot("11-account-after-relaunch")
    }
}
