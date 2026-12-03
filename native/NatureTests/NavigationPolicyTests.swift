import XCTest
@testable import Nature

final class NavigationPolicyTests: XCTestCase {
    private func decision(_ string: String) -> NavigationPolicy.Decision {
        NavigationPolicy.decide(for: URL(string: string)!)
    }

    func testTrustedHostsLoadInApp() {
        XCTAssertEqual(decision("https://www.perplexity.ai/search"), .allow)
        XCTAssertEqual(decision("https://perplexity.ai/"), .allow)
        XCTAssertEqual(decision("https://labs.perplexity.ai/"), .allow)
    }

    func testLookalikeHostsGoToSystemBrowser() {
        XCTAssertEqual(decision("https://evilperplexity.ai/"), .openExternally)
        XCTAssertEqual(decision("https://perplexity.ai.evil.com/"), .openExternally)
        XCTAssertEqual(decision("https://example.com/"), .openExternally)
    }

    func testInsecureAndExoticSchemesAreBlocked() {
        XCTAssertEqual(decision("http://www.perplexity.ai/"), .block)
        XCTAssertEqual(decision("javascript:alert(1)"), .block)
        XCTAssertEqual(decision("file:///etc/passwd"), .block)
        XCTAssertEqual(decision("data:text/html,hi"), .block)
        XCTAssertEqual(decision("myapp://open"), .block)
    }

    func testMailAndPhoneGoToSystem() {
        XCTAssertEqual(decision("mailto:a@example.com"), .openExternally)
        XCTAssertEqual(decision("tel:+491234"), .openExternally)
    }

    func testAboutBlankOnly() {
        XCTAssertEqual(decision("about:blank"), .allow)
        XCTAssertEqual(decision("about:config"), .block)
    }

    func testRedactionDropsQueryAndFragment() {
        let url = URL(string: "https://www.perplexity.ai/api/auth/callback/email?callbackUrl=x&token=secret#frag")!
        let redacted = Log.redacted(url)
        XCTAssertEqual(redacted, "https://www.perplexity.ai/api/auth/callback/email")
        XCTAssertFalse(redacted.contains("secret"))
    }
}
