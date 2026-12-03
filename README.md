# Margin

A minimal iOS reader for nature.com. It keeps you signed in, shows articles as clean typography without the site's clutter, and saves your highlights and notes on the device.

## Features

| Area | What it does |
|---|---|
| **Stays signed in** | Restores your nature.com session at every launch from an encrypted Keychain copy, including the session cookies that WebKit normally drops when the app quits. It renews the session when the app comes to the foreground (if more than 6 h old) and through iOS background app refresh. |
| **Reader** | Loads the article with your session and extracts title, authors, abstract, sections, figures, tables, equations (KaTeX) and references. Then it renders them in a single quiet column. Themes: dark (default), sepia, light, auto. Serif or sans, size, line spacing and line width are adjustable. Your reading position is saved. |
| **Highlights** | Select text, then pick one of four colours or add a note. Each colour also has its own shape (●■▲◆) in the app and its own underline style in the text, so you can tell them apart without relying on colour. Highlights re-anchor by quote and context, so they survive small edits to the article. The Library collects them all. You can filter them, jump to them in the text, and export them as Markdown. |
| **Listen** | Tap the headphones to have the article read aloud, English only. **On device** (default) uses Apple's speech engine with the best installed English voice. Premium and Enhanced voices sound natural, work offline and send nothing anywhere. **Cloud** (optional) uses ElevenLabs with your own API key. The paragraph being read is highlighted and followed on screen. Playback continues in the background and on the lock screen, with speed control and skipping by paragraph. |
| **Discover** | Latest articles from the journals you pick (via their RSS feeds). The Search tab accepts a nature.com link, a DOI or a search term. Article links you tap while browsing open in the reader. |
| **Offline** | Articles you have opened are cached as extracted text. Saved and highlighted articles open without a connection (images need network). |
| **Privacy** | No accounts, analytics or servers. Ad and tracking requests on nature.com are blocked. RSS feeds are fetched without cookies. |

## Build

Requirements: Xcode 26 or later, iOS 26 deployment target, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
xcodegen generate
open Margin.xcodeproj
```

In Xcode, open **Signing & Capabilities** and select your team. If you need a different bundle identifier, change `PRODUCT_BUNDLE_IDENTIFIER` in `project.yml`. Then run on your iPhone.

## Using it

1. **Account → Sign in to nature.com.** This opens the Springer Nature sign-in page. Sign in with your Springer Nature account or through your institution, then tap **Done**. The session is saved to the Keychain and restored at every launch.
2. **Latest** lists new articles. Use the filter button to choose journals.
3. In an article: select text to highlight, tap a highlight to recolour, annotate or delete it. **Aa** sets typography. The bookmark saves the article to the Library.

4. **Listening:** tap the headphones in an article. Choose the engine, the voice and the speed in **Account › Listening**. For the most natural on-device voice, open the iOS Settings app, search for "Voices", and download an English Premium voice. To use the cloud voice, paste your ElevenLabs API key there and pick a voice.

If an article opens as *Abstract only*, nature.com did not grant full text for that session. Sign in again or check your institutional access, then use **More → Reload from nature.com**.

## How it works

```
Margin/
  App/            entry point, tabs, background refresh registration
  Session/        SessionKeeper (restore, snapshot, keep-alive), CookieVault (Keychain), WebConfig + content blocker
  Reader/         ArticleLoader (off-screen authenticated WKWebView + extract.js), ReaderModel, ReaderScreen, JS bridge
  Models/         SwiftData: Article, Highlight; ArticleContent (extracted JSON); reader settings
  Feed/           RSS 1.0 / 2.0 / Atom parser, journal list
  Library/        saved articles and highlights, Markdown export
  Discover/       Latest feed, Search + in-app nature.com browser
  Account/        session status and controls
  Speech/         SpeechController (player, lock screen), OnDeviceEngine (AVSpeechSynthesizer),
                  CloudEngine + ElevenLabs client (Keychain key, audio cache), listening settings
  Resources/Reader/
    extract.js    runs inside the nature.com page (isolated JS world, page scripts off)
    sanitize.js   allowlist HTML sanitizer (used at extraction and again at render)
    reader.html/.css/.js  the reading view and highlight engine
    vendor/katex  KaTeX 0.19.1 (MIT) for equations
```

**Session handling.** WebKit keeps persistent cookies, but it discards session-only cookies when the process ends. That is the usual reason an app forgets a login. `SessionKeeper` mirrors every nature.com / Springer Nature / OpenAthens cookie into a Keychain item (`AfterFirstUnlockThisDeviceOnly`, never synced). It writes them back into WebKit before anything loads. A keep-alive request to the nature.com home page passes through nature.com's identity service (`idp.nature.com`), which renews sliding sessions; the refreshed cookies are captured. The app marks you "Signed in" once a sign-in form was submitted and the flow returned to nature.com. If an article comes back as *Abstract only*, the session has ended.

**Security notes**

- Extracted HTML is sanitized twice with an allowlist (no scripts, handlers, iframes, `javascript:` URLs). The reader page has a strict CSP (`default-src 'none'`), so even a sanitizer bug cannot run script.
- The reader web view uses a non-persistent data store. Your session cookies never reach it.
- Logging uses `os.Logger` with dynamic values private by default. Cookie values are never logged. To see debug logs, filter Console.app by the subsystem `io.github.maxpolwin.Margin`.
- Cloud speech is opt-in. Only the article text is sent to ElevenLabs. The API key stays in the Keychain, and generated audio is cached in the app's Caches folder (you can clear it in Settings). OpenAI's speech endpoint was not used because its TTS models shut down on 6 January 2027 ([OpenAI docs](https://developers.openai.com/api/docs/guides/text-to-speech)).
- No secrets live in the code. Your nature.com password is entered only on nature.com's own sign-in page. iCloud Keychain AutoFill works there.

**Limits**

- Extraction targets nature.com's current article markup, with generic fallbacks. If nature.com changes its layout, `extract.js` needs updating; the fixture in `Tests/js/fixtures` shows the structure it expects.
- How long you stay signed in still depends on the server. If Springer Nature ends the session (password change, server-side expiry), sign in once more.
- iOS decides when background refresh runs. Opening the app also renews the session.

## Tests

```sh
# Reader JavaScript (extractor, sanitizer, rendering, highlight anchoring) in headless Chromium
npm install --no-save playwright && npx playwright install chromium
node --test Tests/js/reader.test.mjs

# Swift unit tests (URL rules, cookie vault incl. Keychain round-trip, feed parser, JS bridge, speech)
xcodebuild test -project Margin.xcodeproj -scheme Margin -destination 'platform=iOS Simulator,name=iPhone 17'
```

CI runs both on every push (`.github/workflows/ci.yml`).

## Disclaimer

Margin is a personal reading tool and is not affiliated with Springer Nature. It only shows content that your own account or institution already gives you access to.
