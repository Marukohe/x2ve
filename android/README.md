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
code and long strings without spaces. It compares the rendered widths of `iiii` and `WWWW` in code blocks
and inline code, captures both appearances and swipes a wide table to check scrolling.
`AccountTest` also opens the mock code topic, long-presses code to select text and scrolls to a nested reply.

For a phone with personal data, use a separate debug application ID and its matching test package.
Run the installed tests with `am instrument` instead of `scripts/test.sh`, which changes an emulator keyboard
setting and lets Gradle uninstall the packages. Forward the mock port with `adb reverse`. The instrumentation
arguments `-e port 8378` (the default) and `-e appearance Light` or `-e appearance Dark` select the loopback
port and in-app appearance for `AccountTest`. Screenshots capture only the app's Compose window.

Releases are signed when an untracked `keystore.properties` gives `storeFile`, `storePassword`, `keyAlias` and `keyPassword`. Keep the key safe: updates must be signed with the same one.

Interface text lives in `app/src/main/assets/strings.json`, keyed by the English text and read through `tr()`, so the language can change without a restart. `scripts/check-strings.py` reports missing, unused or mismatched texts.

## Replying to several people

Type `@` in a reply to pick someone from the topic. Type part of a name to filter the suggestions.
Pick as many names as you like by typing `@` again. This edits the text and keeps the original reply target.
On a hardware keyboard, use ↑ and ↓ to move, Enter or Tab to pick, and Esc to dismiss the suggestions.
Ctrl+Enter or ⌘+Enter sends the reply.

Choose **Reply** on a comment, then **Add people** to select other authors from the loaded replies.
The list puts people who answered or mentioned you first. Choosing the original author again restores
the exact comment you answered. Blocking a recipient removes them if anyone else remains.
Opening the list keeps your selection. Hiding the keyboard closes an empty reply to one person
and keeps an empty reply to several people open.
With a hardware keyboard, tapping the topic ends editing in the same way. Tap again to use a link or floor menu.
With several recipients, the preview and post start with their @names in selection order and the reply
appears at the topic level. A failed send keeps the text and recipients for a manual retry.

## Fonts and icons

Code blocks and inline code use [JetBrains Mono NL Regular 2.304](https://github.com/JetBrains/JetBrainsMono/blob/v2.304/fonts/ttf/JetBrainsMonoNL-Regular.ttf)
so that ASCII characters stay aligned on devices that override the system monospace font.
The unmodified font ships with its [SIL Open Font License 1.1](app/src/main/assets/JetBrainsMono-OFL.txt).

Icons come from [Material Symbols](https://github.com/google/material-design-icons) (Apache License 2.0). `res/font/symbols.ttf` holds only those in use. After naming a new one in code, run `scripts/icons.py`, which says at its top what it needs.

## Topic search

In the sidebar, tap the magnifier. Typing filters nodes locally. Press Search or tap the topic search
row to send the trimmed query to sov2ex.com, without V2EX cookies. Choosing a node for a new topic
only filters nodes. Results can be sorted by relevance or date, up to 1,000 topics. On a tablet they
appear in the list column. Blocked authors are hidden, but the index does not identify the authors of
matching reply excerpts.
