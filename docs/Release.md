# Interlingo 0.2.0

First public release for Apple silicon Macs running macOS 26 or later. Interlingo is free.

- Live subtitles and translations between Mandarin Chinese, English and German.
- Independent desktop and microphone sources, with optional two-way capture and a floating subtitle overlay.
- Three Mandarin reply suggestions with Chinese characters, pinyin and optional English meanings.
- A native Liquid Glass interface with a resizable window.

Apple manages language assets. Whisper Small is optional and downloads separately. The Conversation panel uses built-in phrases when Apple Intelligence is unavailable. Translations and suggestions can be inaccurate.

## Installer and validation

Download `Interlingo-0.2.0-arm64.dmg` and `SHA256SUMS` from [the release](https://github.com/niclasrz/Interlingo/releases/tag/v0.2.0). The app uses a timestamped Developer ID signature with Hardened Runtime. Apple accepted the disk image without issues. Both the disk image and the app have stapled tickets and passed Gatekeeper checks on macOS 27.2.1.

The release checks passed 13 Rust tests in both debug and release, 16 Swift tests including local model generation, and a separate Chrome-to-floating-panel test. Six language directions, a noisy bilingual fixture and Context mode passed the local inference matrix with zero dropped frames. The Chrome test used generated speech.
