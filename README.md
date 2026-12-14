# Interlingo

<img src="macos/Interlingo/Resources/Assets.xcassets/AppIcon.appiconset/icon-128@1x.png" alt="Interlingo icon" width="96">

Interlingo is a free macOS app from SortexNetwork that translates speech from desktop audio or a microphone into live subtitles.

[Official website](https://interlingo.sortexnetwork.com) · [GitHub Releases](https://github.com/niclasrz/Interlingo/releases)

<img src="docs/interlingo-conversation.png" alt="Interlingo translating a Mandarin meeting question, with Mandarin replies, pinyin and English meanings" width="940">

## Features

- Capture the audio of a selected Mac app, all system audio, a microphone, or desktop and microphone together. Set each source’s language direction independently.
- Read translated captions in the main window or a movable floating overlay. Show original speech, Mandarin pinyin, or both.
- Open **Conversation** to see three suggested Mandarin replies to a completed incoming turn. Choose Chinese characters, pinyin or both, with optional English meanings.
- Use the interface in English or German.

Speech recognition and translation support **English, German and Mandarin Chinese**, with six translation directions. Mandarin reply suggestions use built-in phrases or the on-device Apple Intelligence model when available.

## Install

Interlingo requires an **Apple silicon Mac with macOS 26 or later**. Open the notarized ARM64 DMG from [Interlingo 0.2.0](https://github.com/niclasrz/Interlingo/releases/tag/v0.2.0) and drag **Interlingo** to **Applications**. The release includes a SHA-256 checksum file.

Open **Settings → Models** to check your speech and translation assets. Apple manages its language downloads. The optional multilingual Whisper Small model is a separate 190 MB download. Start capture and grant the relevant macOS permission when prompted. Enable the floating overlay with the subtitles toolbar button.

<img src="docs/browser-subtitle.png" alt="Floating Interlingo subtitle displaying the translated meeting question" width="560">

## Privacy

Interlingo processes speech, translations and replies on your Mac. It collects no analytics and saves no recordings or conversation history. Model downloads need an internet connection. Get permission from everyone whose speech you capture. [Privacy details](docs/Privacy.md)

## Build and contribute

The Rust engine handles audio buffering, resampling, voice activity detection and translation scheduling. The Swift and SwiftUI app handles capture, model integration and the interface. [Architecture](docs/Architecture.md)

Install Xcode with the macOS 26 SDK or later, Rust 1.95 or later, and CMake.

```sh
git clone https://github.com/niclasrz/Interlingo.git
cd Interlingo
scripts/build.sh
open dist/Interlingo.app
```

Open an [issue](https://github.com/niclasrz/Interlingo/issues) for reproducible bugs or send a focused pull request. Include your macOS version, source type and language direction. Use synthetic audio or sample text in reports. See the [build and test guide](docs/Build.md) for fixture tests and packaging.

## Licence

Interlingo is available under the [MIT License](LICENSE). Dependencies and optional models carry their own terms and attribution. [Third-party notices](THIRD_PARTY_NOTICES.md)
