# Nature (native iOS + macOS)

SwiftUI + `WKWebView` port of the Electron app in the repository root. One multiplatform target
(iOS 17+, macOS 14+). Features carried over: site chooser (Search / Labs), in-app browsing with
persistent session, emailed sign-in link paste flow.

## Open in Xcode

The `.xcodeproj` is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(MIT, in Homebrew core).

```bash
brew install xcodegen
cd native && xcodegen generate && open Nature.xcodeproj
```

Then in Xcode: select the **Nature** scheme, pick a destination (My Mac, a simulator, or your
iPhone), set your **Team** under Signing & Capabilities (the repo contains no team ID), and Run.
Cmd+U runs the unit tests (navigation allow-list, sign-in link validation, log redaction).

If XcodeGen rejects the spec, the fallback is File > New > Project > Multiplatform > App named
`Nature`, delete the template Swift files, drag in everything under `Nature/` and `NatureTests/`,
set the deployment targets to iOS 17 / macOS 14 and add `Config/Nature-macOS.entitlements`
to the macOS build settings.

## Security notes

- Only HTTPS pages on `perplexity.ai` and its subdomains load in the app. Other HTTPS links open
  in the system browser; `http`, `javascript`, `file`, `data` and custom schemes are blocked.
- The pasted sign-in link must be `https://www.perplexity.ai/api/auth/callback/email?callbackUrl=...`
  (no userinfo, no port). It is never logged and the field is cleared after use.
- Logging uses `os.Logger` (categories `navigation`, `webview`, `auth`). URLs are logged as
  scheme/host/path only; query strings and fragments are dropped.
- macOS builds are sandboxed: network client, microphone and user-selected file read access only.
- No third-party Swift packages. The Electron updater and its call to `raw.githubusercontent.com`
  are not ported.

## Known limits

- "Sign in with Google" does not work inside `WKWebView` (Google blocks embedded browsers). Use the
  email link.
- No app icon yet, no printing, no JavaScript alert/confirm panels.
