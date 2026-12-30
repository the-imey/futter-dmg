# FUtter

Offline push-to-talk dictation for macOS (Apple Silicon) and Windows 11, built on
[Telegram's tinyasr](https://github.com/dkaraush/tinyasr).

## Architecture

| Part | Technology | Role |
| --- | --- | --- |
| `core/` | Rust | tinyasr loading, streaming recognition, catalog, model verification and decompression, C ABI |
| `macos/` | Swift + SwiftUI + AppKit | native menu-bar app, Liquid Glass-style overlay, hotkey, paste, history, settings |
| `windows/` | C# + WinUI 3 | native tray app, acrylic overlay, hotkey, paste, history, settings |
| `assets/` | PNG, TTF, WOFF2 | FUtter wordmark icon and licensed Yekan Bakh Variable font |

The licensed Yekan Bakh files live at `assets/fonts/YekanBakhFaNum-VF.ttf` and
`assets/fonts/YekanBakhFaNum-VF.woff2`; the native apps embed the TTF. No font is
downloaded from the internet.

## What is implemented

- Three-step onboarding: Persian/English primary language cards plus a dropdown
  for every other language in the official tinyasr catalog, explicit **Download**,
  hold-to-talk shortcut, and system access.
- Model catalog pinned to tinyasr commit `c2e03f26` and TinyASR model revision
  `0b8ad96c`, with SHA-256 checks and resumable downloads.
- macOS: menu-bar-only app, native `NSVisualEffectView` glass, global
  modifier-only hotkey via `CGEventTap`, focus check and paste via Accessibility,
  history stored locally as JSON.
- Windows: tray app with low-level keyboard hook, WinUI 3 shell with Mica,
  click-through acrylic overlay, history stored locally as JSON.
- Overlay: 120 x 120 px idle circle, horizontal expansion up to 900 px, wrapping
  and vertical growth after the width limit, live transcript, audio-reactive
  waveform, copy state. macOS animates each word with a 3D flip; Windows flips
  the incoming text block with a 3D projection.

## Build locally

### Core

```bash
cargo test --manifest-path core/Cargo.toml
```

### macOS (arm64)

```bash
bash scripts/build-macos.sh
```

This compiles the Rust static library for `aarch64-apple-darwin`, builds the
SwiftPM executable, creates `AppIcon.icns` from `assets/AppIcon.png`, ad-hoc
signs the app, and emits `dist/FUtter-0.1.0-arm64.zip` and `.dmg`.

### Windows 11 (x64)

```powershell
./scripts/build-windows.ps1
```

Requires .NET 8 SDK and Rust stable. The script builds `futter_core.dll`,
creates `AppIcon.ico` from the same PNG, publishes the unpackaged WinUI 3 app,
and emits `dist/FUtter-0.1.0-win-x64.zip`.

## First launch notes

- macOS builds are ad-hoc signed and not notarised. Open the DMG and run
  `Install FUtter.command`; it copies the app to Applications, clears the
  download quarantine and opens it. If the app is already in Applications and
  macOS says it is damaged, run `xattr -dr com.apple.quarantine /Applications/FUtter.app` once.
- The macOS app shows only a text **FUtter** wordmark inside the app; the app
  icon is used only for the bundle, Dock and menu bar.
- The macOS app needs Microphone, Input Monitoring (global shortcut),
  Accessibility (focused-field check) and Paste/Post Events access. All four are
  explained in the onboarding Access step and can be granted later in Settings.
- Windows needs the microphone privacy toggle under Settings › Privacy & security
  › Microphone. The shortcut uses a local low-level keyboard hook and needs no
  extra permission.

## Verification status

The repository was created on a phone without a local shell, so the native
builds have not yet been compiled locally. GitHub Actions in
`.github/workflows/ci.yml` runs the core tests and both platform builds. The
first CI run is the verification step.

## Privacy

After a language model has been downloaded, all audio processing and history stay
on the device. The app makes no network requests while dictating and never asks
for screen-recording access.
