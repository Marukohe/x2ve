<img src="apple/X2VE/Assets.xcassets/AppIcon.appiconset/light.png" width="96" alt="x2ve icon">

# x2ve

An unofficial [V2EX](https://www.v2ex.com) client for iPhone, iPad, Mac and Android, with a native interface on each.

**[Preview](preview/README.md)** on every platform, in light and dark

- Read home tabs, nodes, topics and member pages without signing in
- Search topics and replies, by best match or newest first
- Replies in nested boxes, as a tree or in five other layouts, with their floor numbers
- Post topics and reply in Markdown, thank, favorite, block and report
- Notifications and the daily check-in
- Three columns on wide screens, dark mode and adjustable text size
- Simplified Chinese, Traditional Chinese and English

## Download

[Releases](https://github.com/Marukohe/x2ve/releases) have a disk image for Macs with macOS 14 or later, both Apple silicon and Intel, and a package for Android 8 or later. If you use version 0.2.1 on Mac, download updates manually. Later versions of the Mac app check for updates periodically and install them only with your approval. For iPhone and iPad, build the app yourself for now.

## Build

| Folder | Contents | Needs |
|---|---|---|
| [`apple/`](apple/README.md) | SwiftUI app for iOS 17, iPadOS 17, macOS 14 or later | Xcode |
| [`android/`](android/README.md) | Compose app for Android 8 or later | JDK 21, Android SDK |
| [`spec/`](spec/README.md) | Conventions and test samples shared by the apps | |

Each folder's README has the details.

## Privacy

The app talks to V2EX directly, and the Mac app also asks GitHub for new versions. Topic search uses [sov2ex.com](https://www.sov2ex.com), an independent index of V2EX: when you submit a search, and only then, your words are sent there, without your V2EX session. Filtering nodes as you type stays on your device. Your password is sent only to V2EX and is not stored; the session stays on your device.

## License

[MIT](LICENSE). The Android icons come from [Material Symbols](https://github.com/google/material-design-icons), under the Apache License 2.0.

x2ve is not affiliated with V2EX.
