# Third-party notices

FUtter is released under the GNU General Public License v3.0 (see `LICENSE`). It uses the following third-party components:

## tinyasr

- Project: https://github.com/dkaraush/tinyasr
- Pinned revision: `ded454fb883c967cbb970a866170ada4b7f85fc9`
- License at that revision: Apache License 2.0
- Note: tinyasr was previously distributed under GPL-3.0-or-later; the pinned commit is titled "License update from GPL-v3 to Apache 2.0" and ships the Apache-2.0 `LICENSE`. Apache-2.0 code is compatible with the GPL-3.0 license of this project. The copyright and license notices of tinyasr remain with their authors.

## Models

All model files are bundled inside the installers and run locally; no audio leaves the device.

- `en-fa.tzf.gz` — TinyASR en-fa model, https://huggingface.co/TelegramMessenger/TinyASR (Apache-2.0 per the model card; retrieved from the official `models/` directory of https://github.com/dkaraush/tinyasr at the pinned revision because the Hugging Face download timed out at packaging time).
- `silero_vad.onnx.gz` — Silero VAD v5/v6, https://github.com/snakers4/silero-vad (MIT), redistributed from tinyasr `models/`.
- `tinypar.tpar.gz` — TinyASR paragraph model, from tinyasr `models/` (Apache-2.0).
- `tinylid.bin.gz` — TinyASR spoken language identification model, from tinyasr `models/` (Apache-2.0).
- Training data attribution: models were trained primarily on YODAS v3 (ESPnet), licensed CC BY 3.0; see the model card for per-source attribution.

## Fonts (bundled for Windows and the floating window)

- Nunito — The Nunito Project Authors, SIL Open Font License 1.1 (https://github.com/googlefonts/nunito).
- Vazirmatn — Saber Rastikerdar, SIL Open Font License 1.1 (https://github.com/rastikerdar/vazirmatn).

## Rust crates

The application links the following open-source crates under their respective licenses (see their repositories for full texts): Tauri 2, tauri-plugin-global-shortcut, tauri-plugin-autostart, tauri-plugin-single-instance, cpal, arboard, enigo, flate2, serde, serde_json, and their transitive dependencies.
