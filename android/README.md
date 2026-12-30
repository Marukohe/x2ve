# x2ve · Android

For phones and tablets with Android 8 or later. It behaves like the Apple app; the shared conventions are in `../spec/README.md`.

- `core/`: parsing, networking, caching, reply relations and Markdown editing in plain Kotlin, without Android. Its tests read `../spec/fixtures`.
- `app/`: the Compose interface. `Root.kt` picks the drawer or, on wide screens, the columns. Screens keep their data in view models (`FeedStore`, `TopicStore`, `MemberStore`).

It needs JDK 21 and the Android SDK. Set `JAVA_HOME` and `ANDROID_HOME`, then:

```sh
./gradlew :core:test             # Core library tests
./gradlew :app:installDebug      # Install on the connected device
scripts/test.sh                  # Interface tests on the connected device
./gradlew :app:assembleRelease   # Small, optimized package
```

`scripts/test.sh` signs in and acts only against `../apple/scripts/mock-v2ex.py`; never test actions on the real site. The tests leave pictures in the app's external files, in `shots`.

`CodeBlockTest` uses local examples to check wrapping in topics and nested replies, including indented
code and long strings without spaces. It captures both appearances and checks that wide tables still scroll.

Releases are signed when an untracked `keystore.properties` gives `storeFile`, `storePassword`, `keyAlias` and `keyPassword`. Keep the key safe: updates must be signed with the same one.

Interface text lives in `app/src/main/assets/strings.json`, keyed by the English text and read through `tr()`, so the language can change without a restart. `scripts/check-strings.py` reports missing, unused or mismatched texts.

## Icons

Icons come from [Material Symbols](https://github.com/google/material-design-icons) (Apache License 2.0). `res/font/symbols.ttf` holds only those in use. After naming a new one in code, run `scripts/icons.py`, which says at its top what it needs.

## Topic search

In the sidebar, tap the magnifier. Typing filters nodes locally. Press Search or tap the topic search
row to send the trimmed query to sov2ex.com, without V2EX cookies. Choosing a node for a new topic
only filters nodes. Results can be sorted by relevance or date, up to 1,000 topics. On a tablet they
appear in the list column. Blocked authors are hidden, but the index does not identify the authors of
matching reply excerpts.
