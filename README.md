# FUtter

Offline push-to-talk dictation for macOS (Apple Silicon + Intel) and Windows 11, built on
[Telegram's tinyasr](https://github.com/dkaraush/tinyasr). UI icons use
[Pixelarticons](https://icons.d2studio.dev/icons?set=pixelarticons).

## Architecture

| Part | Technology | Role |
| --- | --- | --- |
| `core/` | Rust | tinyasr loading, streaming recognition, catalog, model verification and decompression, C ABI |
| `macos/` | Swift + SwiftUI + AppKit | native menu-bar app, Liquid Glass-style overlay, hotkey, paste, history, settings |
| `windows/` | C# + WinUI 3 + Win2D | native tray app, layered glass overlay, hotkey, paste, history, settings |
| `assets/` | PNG, TTF, WOFF2 | FUtter wordmark icon and licensed Yekan Bakh Variable font |

The licensed Yekan Bakh files live at `assets/fonts/YekanBakhFaNum-VF.ttf` and
`assets/fonts/YekanBakhFaNum-VF.woff2`; the native apps embed the TTF. No font is
downloaded from the internet.

## What is implemented

- Three-step onboarding: one language dropdown with Persian/English first,
  explicit **Download**, hold-to-talk shortcut, and only the required system
  access. Download progress stays visible across onboarding and the main window.
- Model catalog pinned to tinyasr commit `c2e03f26` and TinyASR model revision
  `0b8ad96c`, with host-aware checksum handling, gzip validation and resumable
  downloads.
- macOS: menu-bar-only app, native glass surfaces, passive modifier monitors and
  Carbon system hotkeys (no event-tap callback path), focus check and paste via
  Accessibility, atomic self-install, diagnostics copy, history stored locally
  as JSON.
- Windows: single-instance tray app with a low-level keyboard hook, light WinUI 3
  shell, click-through per-pixel transparent Win2D overlay, native-format audio
  capture resampled to 16 kHz, and local JSON history.
- Overlay: macOS uses a 30 x 30 idle circle expanding up to 225 wide and 120
  tall; Windows uses the requested 20% larger 36 x 36 circle expanding up to
  270 x 144. Text and icons are 40% larger again inside those same bubble
  dimensions. Text wraps before growing vertically, releases shrink to the
  circle, macOS uses Core Text for bidi-correct lines and changed-line flips,
  and Windows draws one antialiased capsule with a blurred backdrop, per-word
  morphing, continuous spring-driven width/height and a waveform icon that
  stays centred before speech and while processing.
- History cards on both platforms render every transcript in Yekan Bakh, with
  the transcript text 20% smaller than before (13.6 for RTL, 12 for Latin).

## Build locally

### Core

```bash
cargo test --manifest-path core/Cargo.toml
```

### macOS (universal: Apple Silicon + Intel)

```bash
bash scripts/build-macos.sh
```

This compiles the Rust static library for `aarch64-apple-darwin` and
`x86_64-apple-darwin`, builds the universal SwiftPM executable, creates
`AppIcon.icns` from `assets/AppIcon.png`, ad-hoc signs the app, smoke-tests the
normal window, the quarter-size overlay and its release shrink, shortcut
validation and an atomic self-install in a temporary folder, and emits
`dist/FUtter-0.1.5-universal.zip` and `.dmg`.

### Windows 11 (x64)

```powershell
./scripts/build-windows.ps1
```

Requires .NET 8 SDK and Rust stable. The script builds `futter_core.dll`,
creates `AppIcon.ico` from the same PNG, publishes the unpackaged WinUI 3 app,
and emits `dist/FUtter-0.1.5-win-x64.zip`. The no-dependency test project under
`windows/FUtter.Tests` checks shortcut migration, overlay metrics and motion,
word layout and download source selection.

## First launch notes

- macOS builds are ad-hoc signed and not notarised. Open the DMG and run
  `Install FUtter.command`; it stages and verifies the copy before replacing the
  old app, clears the download quarantine and opens it. Launching FUtter from
  Downloads or the mounted DMG also stages an atomic copy to Applications and
  reopens it there. If the app
  already in Applications and macOS says it is damaged, run
  `xattr -dr com.apple.quarantine /Applications/FUtter.app` once.
- The macOS app shows only a text **FUtter** wordmark inside the app; the app
  icon is used only for the bundle, Dock and menu bar.
- The macOS app needs only Microphone, Input Monitoring (global shortcut) and
  Accessibility (focused-field check and paste). All three are explained in the
  onboarding Access step and can be granted later in Settings. Diagnostic logs
  are written to `~/Library/Logs/FUtter/futter.log`; the menu bar and Settings
  can copy the log together with the latest crash report.
- Windows needs the microphone privacy toggle under Settings › Privacy & security
  › Microphone. The shortcut uses a local low-level keyboard hook and needs no
  extra permission. A normal launch opens the main window; launching with
  `--background` (used by Start at login) stays in the tray.

## Verification status

GitHub Actions in `.github/workflows/ci.yml` runs the core tests, both platform
builds, the macOS launch/overlay/shortcut/install self-tests and the Windows
logic tests. Physical shortcut input, microphone capture and paste still need
the manual checklist on real hardware.

## Privacy

After a language model has been downloaded, all audio processing and history stay
on the device. The app makes no network requests while dictating and never asks
for screen-recording access.
