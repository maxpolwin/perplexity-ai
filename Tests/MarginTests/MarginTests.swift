import XCTest
@testable import Margin

final class NatureLinkTests: XCTestCase {
    func testRecognisesArticleURLs() {
        XCTAssertTrue(NatureLink.isArticle(URL(string: "https://www.nature.com/articles/s41586-024-07000-0")!))
        XCTAssertTrue(NatureLink.isArticle(URL(string: "https://www.nature.com/articles/d41586-025-00001-x?utm_source=rss#Sec1")!))
        XCTAssertFalse(NatureLink.isArticle(URL(string: "https://www.nature.com/articles/s41586-024-07000-0/figures/1")!))
        XCTAssertFalse(NatureLink.isArticle(URL(string: "https://www.nature.com/articles/s41586-024-07000-0.pdf")!))
        XCTAssertFalse(NatureLink.isArticle(URL(string: "https://www.nature.com/nature")!))
        XCTAssertFalse(NatureLink.isArticle(URL(string: "https://evilnature.com/articles/x")!))
    }

    func testKeyIgnoresQueryFragmentAndCase() {
        let a = URL(string: "https://www.nature.com/articles/S41586-024-07000-0?x=1#Sec2")!
        let b = URL(string: "http://nature.com/articles/s41586-024-07000-0/")!
        XCTAssertEqual(NatureLink.key(for: a), NatureLink.key(for: b))
        XCTAssertEqual(NatureLink.canonical(a).absoluteString, "https://www.nature.com/articles/S41586-024-07000-0")
    }

    func testInputParsing() {
        XCTAssertEqual(NatureLink.articleURL(from: " 10.1038/s41586-024-07000-0 ")?.absoluteString,
                       "https://www.nature.com/articles/s41586-024-07000-0")
        XCTAssertEqual(NatureLink.articleURL(from: "https://doi.org/10.1038/nature12373")?.absoluteString,
                       "https://www.nature.com/articles/nature12373")
        XCTAssertEqual(NatureLink.articleURL(from: "doi: 10.1126/science.abc1234.")?.absoluteString,
                       "https://doi.org/10.1126/science.abc1234")
        XCTAssertEqual(NatureLink.articleURL(from: "https://www.nature.com/articles/s41586-024-07000-0?foo")?.absoluteString,
                       "https://www.nature.com/articles/s41586-024-07000-0")
        XCTAssertNil(NatureLink.articleURL(from: "quantum lattice"))
        XCTAssertNil(NatureLink.articleURL(from: "https://example.org/page"))
    }

    func testDomainMatchingIsSuffixSafe() {
        XCTAssertTrue(NatureLink.host("idp.springernature.com", isWithin: NatureLink.sessionDomains))
        XCTAssertTrue(NatureLink.host("nature.com", isWithin: ["nature.com"]))
        XCTAssertFalse(NatureLink.host("notnature.com", isWithin: ["nature.com"]))
        XCTAssertFalse(NatureLink.host("nature.com.evil.io", isWithin: ["nature.com"]))
    }
}

final class CookieVaultTests: XCTestCase {
    func testStoredCookieRoundTripKeepsSessionCookies() throws {
        let original = StoredCookie(name: "sid", value: "abc", domain: ".nature.com", path: "/",
                                    expires: nil, secure: true, httpOnly: true, sameSite: "lax")
        let http = try XCTUnwrap(original.httpCookie)
        XCTAssertTrue(http.isSessionOnly)
        XCTAssertTrue(http.isHTTPOnly)
        let back = StoredCookie(http)
        XCTAssertEqual(back.name, "sid")
        XCTAssertEqual(back.value, "abc")
        XCTAssertNil(back.expires)
        XCTAssertTrue(back.secure)

        let data = try JSONEncoder().encode([original])
        XCTAssertEqual(try JSONDecoder().decode([StoredCookie].self, from: data), [original])
    }

    /// The vault really reaches the Keychain and comes back, session cookies included.
    func testVaultPersistsThroughKeychain() {
        let previous = CookieVault.load()
        defer { if previous.isEmpty { CookieVault.clear() } else { CookieVault.save(previous) } }

        let session = StoredCookie(name: "sid", value: "s1", domain: ".nature.com", httpOnly: true)
        let lasting = StoredCookie(name: "pref", value: "p1", domain: "www.nature.com",
                                   expires: Date(timeIntervalSinceNow: 3600))
        let foreign = StoredCookie(name: "ad", value: "x", domain: ".doubleclick.net")
        XCTAssertEqual(CookieVault.save([session, lasting, foreign]), 2, "Keychain write failed or filter wrong")

        let loaded = CookieVault.load()
        XCTAssertEqual(Set(loaded.map(\.name)), ["sid", "pref"])
        XCTAssertNil(loaded.first { $0.name == "sid" }?.expires, "Session cookie lost its session-only flag")
    }

    func testRelevanceFilter() {
        XCTAssertTrue(CookieVault.isSessionCookie(domain: ".nature.com"))
        XCTAssertTrue(CookieVault.isSessionCookie(domain: "idp.springernature.com"))
        XCTAssertFalse(CookieVault.isSessionCookie(domain: ".doubleclick.net"))
        XCTAssertFalse(CookieVault.isSessionCookie(domain: "nature.com.attacker.net"))
    }

    func testMergeReplacesAndExpires() {
        let old = StoredCookie(name: "a", value: "1", domain: ".nature.com")
        let keep = StoredCookie(name: "b", value: "x", domain: ".nature.com")
        let new = StoredCookie(name: "a", value: "2", domain: ".nature.com")
        let gone = StoredCookie(name: "b", value: "", domain: ".nature.com", expires: Date(timeIntervalSinceNow: -60))
        let merged = CookieVault.merge([old, keep], with: [new])
        XCTAssertEqual(merged.first { $0.name == "a" }?.value, "2")
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(CookieVault.merge([old, keep], with: [gone]).map(\.name), ["a"])
    }

    @MainActor
    func testAccountStateHeuristic() {
        // A public nature.com page proves nothing about the account.
        XCTAssertEqual(SessionKeeper.accountState(for: URL(string: "https://www.nature.com/"), status: 200), .unknown)
        XCTAssertEqual(SessionKeeper.accountState(for: URL(string: "https://idp-personal-authenticator.springernature.com/gateway?x"), status: 200), .signedOut)
        XCTAssertEqual(SessionKeeper.accountState(for: URL(string: "https://idp.springernature.com/authorize?x"), status: 200), .signedOut)
        XCTAssertEqual(SessionKeeper.accountState(for: URL(string: "https://www.nature.com/login"), status: 200), .signedOut)
        XCTAssertEqual(SessionKeeper.accountState(for: URL(string: "https://www.nature.com/"), status: 503), .unknown)
    }
}

final class FeedParserTests: XCTestCase {
    func testParsesNatureRDF() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#" xmlns="http://purl.org/rss/1.0/"
                 xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:prism="http://prismstandard.org/namespaces/basic/2.0/"
                 xmlns:content="http://purl.org/rss/1.0/modules/content/">
          <channel rdf:about="https://www.nature.com/nature.rss"><title>Nature</title></channel>
          <item rdf:about="https://www.nature.com/articles/s41586-026-00001-1">
            <title><![CDATA[Coherent dynamics &amp; <i>lattices</i>]]></title>
            <link>https://www.nature.com/articles/s41586-026-00001-1</link>
            <content:encoded><![CDATA[<p>Nature, Published online: 18 November 2026; <a href="https://www.nature.com/articles/s41586-026-00001-1">doi:10.1038/s41586-026-00001-1</a></p>We show a lattice.]]></content:encoded>
            <dc:creator>Ada Example</dc:creator>
            <dc:creator>Ben Placeholder</dc:creator>
            <dc:date>2026-11-18</dc:date>
            <prism:publicationName>Nature</prism:publicationName>
            <prism:doi>10.1038/s41586-026-00001-1</prism:doi>
          </item>
          <item rdf:about="https://www.nature.com/articles/d41586-026-00002-2">
            <title>News piece</title>
            <dc:date>2026-11-19T08:00:00Z</dc:date>
          </item>
        </rdf:RDF>
        """
        let items = FeedParser.parse(Data(xml.utf8), journal: "Fallback")
        XCTAssertEqual(items.count, 2)
        let first = items[0]
        XCTAssertEqual(first.title, "Coherent dynamics & lattices")
        XCTAssertEqual(first.authors, ["Ada Example", "Ben Placeholder"])
        XCTAssertEqual(first.doi, "10.1038/s41586-026-00001-1")
        XCTAssertEqual(first.journal, "Nature")
        XCTAssertEqual(first.summary, "We show a lattice.")
        XCTAssertNotNil(first.date)
        XCTAssertEqual(items[1].link.absoluteString, "https://www.nature.com/articles/d41586-026-00002-2")
        XCTAssertEqual(items[1].journal, "Fallback")
        XCTAssertNotNil(items[1].date)
    }

    func testParsesAtomAndRejectsNonHTTPLinks() {
        let xml = """
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry><title>Atom entry</title><link href="https://www.nature.com/articles/x1"/>
            <updated>2026-11-01T10:00:00Z</updated><author><name>C. Sample</name></author></entry>
          <entry><title>Bad</title><link href="javascript:alert(1)"/></entry>
        </feed>
        """
        let items = FeedParser.parse(Data(xml.utf8), journal: "J")
        XCTAssertEqual(items.map(\.title), ["Atom entry"])
        XCTAssertEqual(items[0].authors, ["C. Sample"])
    }
}

final class ReaderEventTests: XCTestCase {
    func testDecodesMessages() {
        guard case .selection(true)? = ReaderEvent(["type": "selection", "active": true] as [String: Any]) else { return XCTFail() }
        guard case .progress(let p)? = ReaderEvent(["type": "progress", "value": NSNumber(value: 0.5)] as [String: Any]) else { return XCTFail() }
        XCTAssertEqual(p, 0.5)
        XCTAssertNil(ReaderEvent(["type": "image", "src": "http://insecure/x.png"] as [String: Any]))
        XCTAssertNil(ReaderEvent(["type": "unknown"] as [String: Any]))
        XCTAssertNil(ReaderEvent("not a dict"))
    }
}

final class SpeechTests: XCTestCase {
    func testSegmentsSplitLongParagraphsAtSentences() {
        let sentence = "This sentence is about coherent lattice dynamics in a synthetic system. "
        let long = String(repeating: sentence, count: 40)          // ~2,900 characters
        let segs = SpeechSegment.make(from: [(index: 0, text: "Title", isHeading: true),
                                             (index: 1, text: long, isHeading: false)], limit: 1200)
        XCTAssertEqual(segs.first, SpeechSegment(paragraph: 0, text: "Title", isHeading: true))
        XCTAssertGreaterThan(segs.count, 3)
        XCTAssertTrue(segs.dropFirst().allSatisfy { $0.paragraph == 1 && $0.text.count <= 1200 })
        XCTAssertTrue(segs.dropFirst().allSatisfy { $0.text.hasSuffix(".") })
        let rejoined = segs.dropFirst().map(\.text).joined(separator: " ")
        XCTAssertEqual(rejoined.filter { $0 == "." }.count, 40)
    }

    func testEnglishOnly() {
        XCTAssertTrue(SpeechLanguage.isEnglish("We report coherent dynamics in a synthetic lattice, sustained for long times well beyond previous reports."))
        XCTAssertFalse(SpeechLanguage.isEnglish("Wir berichten über kohärente Dynamik in einem synthetischen Gitter, die deutlich länger anhält als bisher berichtet."))
    }

    @MainActor
    func testControllerRefusesNonEnglish() {
        let c = SpeechController()
        c.start(articleKey: "k", title: "T", subtitle: "",
                paragraphs: [(index: 0, text: "Nous rapportons une dynamique cohérente dans un réseau synthétique, maintenue bien plus longtemps que prévu.", isHeading: false)],
                from: 0)
        XCTAssertEqual(c.status, .failed("Listening is available for English articles only."))
        XCTAssertNil(c.articleKey)
    }
}
