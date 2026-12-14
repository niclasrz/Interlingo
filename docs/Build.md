# Building, checking and installing

Build on an Apple silicon Mac with Xcode and the macOS 26 SDK or later. The minimum app runtime is macOS 26.0.

Building requires Xcode including the command-line tools, stable Rust 1.95 or newer with rustfmt and Clippy, CMake, curl, shasum and the standard macOS packaging tools. For the first build, allow Cargo to fetch locked crates and allow the script to fetch the pinned whisper.cpp release from GitHub. Runtime model assets are separate.

```sh
scripts/build.sh
open dist/Interlingo.app
scripts/package.sh
(cd dist && shasum -a 256 -c SHA256SUMS)
```

The build verifies the upstream source archive and uses static ggml libraries with Accelerate and embedded Metal kernels. The Swift package points to those local archives. Run scripts/native.sh once before direct SwiftPM commands. When migrating an older build cache or doing a clean native rebuild, move the repository's ignored .local/native directory aside and run scripts/whisper.sh. No system library paths need modification. Release signing uses SIGN_IDENTITY if set, otherwise the first available Developer ID Application identity, otherwise local ad hoc signing. Timestamps, signatures and disk image metadata vary. This is a repeatable build procedure, without a bitwise reproducibility guarantee.

The disk image script verifies the signed app and image, mounts the result read-only, compares executables and checks the Applications link. The --existing flag repackages an already verified dist/Interlingo.app. Installing the built app only requires copying it into Applications. See [the disk image instructions](Install.txt). No notarization submission, remote publication or update service is part of the scripts.

## Distribution

### Developer ID

Build and package with a Developer ID Application identity. Submit the signed DMG with [notarytool](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) using a Keychain profile configured for your team. Check the Apple submission log, staple and validate the DMG, and run Gatekeeper assessments on both the image and its mounted app. Regenerate `SHA256SUMS` after stapling because stapling changes the image bytes.

### Mac App Store

`scripts/build.sh --app-store` writes a local sandboxed candidate to `dist/app-store/Interlingo.app`. It uses the production bundle ID, microphone and Core Audio access, and an outbound connection entitlement for the optional model download. It includes a privacy manifest, a Privacy Policy link in the Help menu and the Productivity category.

For a submission, obtain a Mac App Store Connect provisioning profile for the explicit bundle ID `net.sortexnetwork.interlingo` and install the Apple Distribution application and Mac Installer Distribution identities with their private keys. Copy the sandboxed bundle to a staging directory and place the profile at `Contents/embedded.provisionprofile`. Use a copy of `macos/Interlingo-AppStore.entitlements` with the profile's `com.apple.application-identifier` and `com.apple.developer.team-identifier` values. Sign the staged app with the profile's Apple Distribution identity, a secure timestamp and Hardened Runtime. Use `productbuild --component <app> /Applications --sign <installer-identity> <output.pkg>`, then check the package signature with `pkgutil --check-signature`. See [Apple's packaging instructions](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution) and [provisioning profile setup](https://developer.apple.com/help/account/provisioning-profiles/create-an-app-store-provisioning-profile).

Before submission, validate the package in App Store Connect and use a provisioned test build to check selected-app and whole-system audio, microphone, two-way capture, shortcuts and the model download inside App Sandbox. Complete App Store Connect metadata, including App Privacy and the [privacy policy URL](https://interlingo.sortexnetwork.com/privacy/).

## Tests

```sh
cargo fmt --all -- --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace
cargo build --workspace --release
scripts/test.sh
INTERLINGO_REPLY_MODEL=1 scripts/test.sh --matrix
scripts/audit.sh
scripts/soak.sh
```

The default test script runs the Rust checks, generates temporary speech files with installed macOS voices, exercises the static bridge and runs Swift Testing including simultaneous Mandarin and English model inference. INTERLINGO_REPLY_MODEL=1 also tests guided local reply generation on a fixed Mandarin hiking example. The clipboard test uses a private temporary pasteboard. The matrix adds all six directions, a noisy bilingual fixture and context mode. It applies an outbound-deny policy to each inference process with the macOS sandbox utility. It requires locally installed language assets, Whisper for missing speech assets, Apple Intelligence for context tests and the selected system voices. The development utilities need Ruby to summarize the soak, plus jq and network connectivity for the public dependency audit. The shipped app requires none of these utilities. The soak records only generated fixtures and aggregate process statistics in an ignored run directory.

## Live checks

Run these separately, with permission from anyone audible. They exercise the calling test host's own macOS grants. Those grants do not establish the installed app’s permissions.

```sh
scripts/browser-test.sh --core-panel
scripts/browser-test.sh --panel
scripts/app-test.sh --core
TEST_BUNDLE='' scripts/app-test.sh --core
scripts/app-test.sh
scripts/browser-test.sh --screen
scripts/compile-test.sh MicrophoneTest macos/Interlingo/AudioCapture/*.swift
.local/MicrophoneTest
.local/MicrophoneTest BuiltInMicrophoneDevice
```

The browser panel tests play a known local recording in a temporary Chrome profile, check the transcript and translation, and render the real panel. The --core-panel option targets Chrome alone through Core Audio. The --panel option captures all system audio through ScreenCaptureKit. Close unrelated audio sources first. The application test uses an isolated native player. The Chrome-only --screen test exposed helper-process silence. A Core Audio test is available through scripts/browser-test.sh without flags or the signed-bundle wrapper scripts/capture-test.sh with an explicit bundle ID. A user must respond to the operating system if prompted. The microphone harness measures level delivery and shutdown without transcribing or retaining live speech.

## Dependencies and licenses

The lockfile restricts the engine to three dependencies. On this build, the OSV batch query returned no entries for the exact three crate versions and the upstream GitHub whisper.cpp security-advisory list returned no entries. This check cannot exclude undisclosed vulnerabilities or cover every nested source in ggml. The model manager verifies a pinned weight file before loading. See [third-party notices](../THIRD_PARTY_NOTICES.md) and [the model manifest](../models/manifests/small.json).
