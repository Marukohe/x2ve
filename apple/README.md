# x2ve · Apple

- `X2VEKit/`: parsing, networking, caching and reply relations, with no interface code. Conventions are in `../spec/README.md`.
- `X2VE/`: SwiftUI interface for iPhone, iPad (iOS 17+) and Mac (macOS 14+, Mac Catalyst). `Layout.swift` picks the drawer or the three columns; `Platform.isMac` marks what differs on a Mac.
- `Updater/`: a small service inside the Mac app that installs updates from GitHub releases. The app is sandboxed and cannot replace itself, so the service does it, and only with a newer version signed by the same developer. An app you sign yourself finds updates but does not install them. Releases need a `x2ve-<version>.dmg`.
- `X2VEUITests/`: `ReadingTests` uses the real network. `AccountTests` signs in and acts only against `scripts/mock-v2ex.py`; never test actions on the real site. On the iOS 27 simulator, typing in a field with autocorrection deadlocks, so turn it off for new fields.
- `X2VE/Debug/IdleCount.swift` corrects XCTest's count of running animations. Now and then, mostly when the keyboard comes back, UIKit reports the start of an animation twice and its end once, and a test then waits a minute at every step although the app is idle. Only simulator debug builds have it, and only tests against the mock site turn it on. It relies on names inside UIKit and XCTest: if `uitest.sh` prints `IdleCount: off`, a new version has changed them and tests may hang now and then again.

The scripts sync the project to a Mac over ssh and build there, so it can be edited on any system. Name the Mac first, for example `export MAC_BUILD_HOST=mac`:

```sh
scripts/remote.sh 'cd apple/X2VEKit && swift test'                       # Core library tests
scripts/remote.sh 'apple/scripts/uitest.sh dark'                         # UI tests, exports screenshots
scripts/remote.sh 'DEVICE=x2ve-ipad MODEL="iPad Pro 13-inch (M5)" ONLY=WideTests apple/scripts/uitest.sh light'  # On an iPad
scripts/remote.sh 'TEST_RUNNER_PORTRAIT=1 DEVICE=x2ve-ipad MODEL="iPad Pro 13-inch (M5)" ONLY=AccountTests apple/scripts/uitest.sh light'  # On an iPad held upright; otherwise it lies on its side
scripts/remote.sh 'apple/scripts/shots.sh "iPhone 17" light home t/123'  # Screenshots of given screens
scripts/remote.sh 'apple/scripts/mac.sh Release'                         # Mac app, signed for that Mac only
scripts/remote.sh 'apple/scripts/mac-shots.sh light'                     # Pictures of the Mac app, even while the Mac is locked
```

`mac-shots.sh` leaves separate pictures of the title bar, page and sheet; `scripts/join-mac-shots.py` joins them.

Interface text lives in `X2VE/Localizable.xcstrings`, keyed by the English text and read through `tr()`. `scripts/check-strings.py` reports missing, unused or mismatched strings.

Node icons are listed in `X2VE/NodeIcon.swift`. After changing them, run `scripts/remote.sh 'cd apple && python3 scripts/check-icons.py'`.

Samples are in `../spec/fixtures`. When the site changes, update the html by hand and never commit a captured page, which holds other people's posts. Then rewrite the expected files with `UPDATE_FIXTURES=1 swift test`, then review them by hand.

## Smoothness

`scripts/remote.sh 'apple/scripts/perf.sh <label>'` scrolls and opens screens by itself in an optimized build against the mock site, and prints how long the main thread was busy. With `DEVICE=x2ve-ipad` it resizes the sidebar instead. Compare two versions on the same, otherwise idle Mac: the simulator cannot tell what a phone will do, only which version is lighter.

- Keep slow work out of rows: threads, texts and their heights are prepared in the background (`TopicStore.arranged`, `Prose.prepare`), text views are reused (`ProsePool`), and avatars are cut to shape when decoded.
- Rows are `Equatable`, so state changes on a screen do not rebuild them. A new input of a row must be part of its `==`.
- `WarmUp` pays first-use costs right after launch, off screen.
