# x2ve · Apple

- `X2VEKit/`: parsing, networking, caching and reply relations, with no interface code. Conventions are in `../spec/README.md`.
- `X2VE/`: SwiftUI interface, iPhone only for now (iOS 17+).
- `X2VEUITests/`: `ReadingTests` uses the real network. `AccountTests` signs in and acts only against `scripts/mock-v2ex.py`; never test actions on the real site. On the iOS 27 simulator, typing in a field with autocorrection deadlocks, so turn it off for new fields.

The scripts sync the project to a Mac over ssh and build there, so it can be edited on any system. Name the Mac first, for example `export MAC_BUILD_HOST=mac`:

```sh
scripts/remote.sh 'cd apple/X2VEKit && swift test'                       # Core library tests
scripts/remote.sh 'apple/scripts/uitest.sh dark'                         # UI tests, exports screenshots
scripts/remote.sh 'apple/scripts/shots.sh "iPhone 17" light home t/123'  # Screenshots of given screens
```

Interface text lives in `X2VE/Localizable.xcstrings`, keyed by the English text and read through `tr()`. `scripts/check-strings.py` reports missing, unused or mismatched strings.

Node icons are listed in `X2VE/NodeIcon.swift`. After changing them, run `scripts/remote.sh 'cd apple && python3 scripts/check-icons.py'`.

Samples are in `../spec/fixtures`. When the site changes, update the html by hand and never commit a captured page, which holds other people's posts. Then rewrite the expected files with `UPDATE_FIXTURES=1 swift test`, then review them by hand.
