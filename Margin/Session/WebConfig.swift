import Foundation
import WebKit

/// Shared WebKit configuration for every view that talks to nature.com.
enum WebConfig {
    /// Mobile Safari token, so nature.com serves its normal mobile pages.
    static let safariToken = "Version/26.0 Mobile/15E148 Safari/604.1"
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) " + safariToken

    /// Configuration bound to the persistent default data store (the logged-in session).
    @MainActor
    static func authenticated(javaScript: Bool = true) -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.applicationNameForUserAgent = safariToken
        config.defaultWebpagePreferences.allowsContentJavaScript = javaScript
        config.defaultWebpagePreferences.preferredContentMode = .mobile
        config.dataDetectorTypes = []
        if let rules = ContentBlocker.shared.rules {
            config.userContentController.add(rules)
        }
        return config
    }
}

/// Blocks third-party ad and tracking hosts on nature.com pages. Fewer requests,
/// faster loads, and less of the reading session leaves the device.
@MainActor
final class ContentBlocker {
    static let shared = ContentBlocker()
    private(set) var rules: WKContentRuleList?

    private static let blockedHosts = [
        "doubleclick.net", "googlesyndication.com", "googletagmanager.com", "googletagservices.com",
        "google-analytics.com", "adservice.google.com", "hotjar.com", "scorecardresearch.com",
        "adnxs.com", "crwdcntrl.net", "facebook.net", "connect.facebook.net", "snap.licdn.com",
        "ads.linkedin.com", "analytics.twitter.com", "static.ads-twitter.com", "chartbeat.com",
        "chartbeat.net", "permutive.com", "permutive.app", "cdn.cookielaw.org", "onetrust.com",
        "qualtrics.com", "newrelic.com", "nr-data.net", "trendmd.com", "addthis.com", "outbrain.com",
        "taboola.com", "pubmatic.com", "rubiconproject.com", "casalemedia.com", "criteo.com",
        "criteo.net", "bing.com", "clarity.ms", "tiktok.com", "quantserve.com", "omtrdc.net",
        "demdex.net", "everesttech.net", "ensighten.com", "polarbyte.com"
    ]

    func prepare() async {
        guard rules == nil else { return }
        let rulesJSON = Self.blockedHosts.map { host -> [String: Any] in
            let escaped = NSRegularExpression.escapedPattern(for: host)
            return [
                "trigger": ["url-filter": "^https?://([^/]+\\.)?\(escaped)[:/]", "load-type": ["third-party"]],
                "action": ["type": "block"]
            ]
        }
        do {
            let data = try JSONSerialization.data(withJSONObject: rulesJSON)
            let json = String(decoding: data, as: UTF8.self)
            rules = try await WKContentRuleListStore.default()
                .compileContentRuleList(forIdentifier: "margin.blocklist.v1", encodedContentRuleList: json)
            Log.web.debug("Content blocker compiled (\(Self.blockedHosts.count, privacy: .public) hosts)")
        } catch {
            Log.web.error("Content blocker failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
