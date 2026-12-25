# x2ve

A V2EX client. `spec/` holds the conventions and samples shared by all platforms; `apple/` is the app for iPhone, iPad and Mac, and `android/` the one for Android phones and tablets. Each has a `README.md`.

## Language

- Write docs, code comments, script output and commit messages in English.
- The app's interface is in Simplified Chinese, Traditional Chinese and English. Never hard-code interface text: use `tr("English text")`, add all three languages to `apple/X2VE/Localizable.xcstrings` or `android/app/src/main/assets/strings.json`, and run `scripts/check-strings.py` of that app.

## Git

- One commit per change. The title says what changed and the body says why.
- Do not commit keys, tokens, `X2VE.Local.xcconfig`, `keystore.properties` or build output.
