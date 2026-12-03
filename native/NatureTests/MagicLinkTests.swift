import XCTest
@testable import Nature

final class MagicLinkTests: XCTestCase {
    private let valid = "https://www.perplexity.ai/api/auth/callback/email?callbackUrl=https%3A%2F%2Fwww.perplexity.ai%2F&token=abc&email=a%40example.com"

    func testAcceptsRealLookingLink() {
        XCTAssertNotNil(MagicLink.validated(valid))
    }

    func testTrimsWhitespaceAndNewlines() {
        XCTAssertNotNil(MagicLink.validated("  \n" + valid + "\n "))
    }

    func testRejectsWrongHostSchemeAndPath() {
        XCTAssertNil(MagicLink.validated(valid.replacingOccurrences(of: "www.perplexity.ai/api", with: "evil.example/api")))
        XCTAssertNil(MagicLink.validated(valid.replacingOccurrences(of: "https://", with: "http://")))
        XCTAssertNil(MagicLink.validated(valid.replacingOccurrences(of: "/callback/email", with: "/callback/other")))
        XCTAssertNil(MagicLink.validated(valid.replacingOccurrences(of: "/email?", with: "/email/extra?")))
    }

    func testRejectsUserInfoTrick() {
        XCTAssertNil(MagicLink.validated("https://www.perplexity.ai@evil.example/api/auth/callback/email?callbackUrl=x"))
    }

    func testRejectsPortOverride() {
        XCTAssertNil(MagicLink.validated("https://www.perplexity.ai:8443/api/auth/callback/email?callbackUrl=x"))
    }

    func testRequiresCallbackUrlParameter() {
        XCTAssertNil(MagicLink.validated("https://www.perplexity.ai/api/auth/callback/email?token=abc"))
    }

    func testRejectsEmptyAndOversizedInput() {
        XCTAssertNil(MagicLink.validated(""))
        XCTAssertNil(MagicLink.validated(valid + String(repeating: "a", count: MagicLink.maxLength)))
    }

    func testVerifyRequestPageDetection() {
        XCTAssertTrue(MagicLink.isVerifyRequestPage(URL(string: "https://www.perplexity.ai/auth/verify-request")))
        XCTAssertFalse(MagicLink.isVerifyRequestPage(URL(string: "https://www.perplexity.ai/search")))
        XCTAssertFalse(MagicLink.isVerifyRequestPage(URL(string: "https://evil.example/auth/verify-request")))
        XCTAssertFalse(MagicLink.isVerifyRequestPage(nil))
    }
}
