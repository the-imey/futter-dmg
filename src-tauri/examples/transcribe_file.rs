//! Stage 1 helper: transcribe a WAV file (16-bit PCM or 32-bit float, any rate, mono/stereo) with the bundled
//! en-fa model, fully offline. Run from the repository root:
//!
//!   cargo run --release --manifest-path src-tauri/Cargo.toml --example transcribe_file -- /path/to/audio.wav [fa|en]
//!
//! The first run uncompresses the bundled `.gz` models into `target/futter-test-models` (or the directory in
//! `FUTTER_MODELS_DIR` when that already contains the uncompressed models).

use futter_lib::audio::Resampler;
use futter_lib::engine::{prepare_models, Engine};
use std::path::{Path, PathBuf};

struct Wav {
    samples: Vec<f32>,
    rate: u32,
}

fn read_wav(path: &Path) -> Result<Wav, String> {
    let bytes = std::fs::read(path).map_err(|e| format!("cannot read {}: {e}", path.display()))?;
    if bytes.len() < 12 || &bytes[0..4] != b"RIFF" || &bytes[8..12] != b"WAVE" {
        return Err("not a RIFF/WAVE file".into());
    }
    let mut format = 0u16;
    let mut channels = 0usize;
    let mut rate = 0u32;
    let mut bits = 0u16;
    let mut data: Option<&[u8]> = None;
    let mut pos = 12usize;
    while pos + 8 <= bytes.len() {
        let id = &bytes[pos..pos + 4];
        let size = u32::from_le_bytes(bytes[pos + 4..pos + 8].try_into().unwrap()) as usize;
        let body_start = pos + 8;
        let body_end = body_start.saturating_add(size).min(bytes.len());
        if id == b"fmt " && body_end - body_start >= 16 {
            format = u16::from_le_bytes(bytes[body_start..body_start + 2].try_into().unwrap());
            channels = u16::from_le_bytes(bytes[body_start + 2..body_start + 4].try_into().unwrap()) as usize;
            rate = u32::from_le_bytes(bytes[body_start + 4..body_start + 8].try_into().unwrap());
            bits = u16::from_le_bytes(bytes[body_start + 14..body_start + 16].try_into().unwrap());
        } else if id == b"data" {
            data = Some(&bytes[body_start..body_end]);
        }
        pos = body_start + size + (size & 1);
    }
    let data = data.ok_or("WAV has no data chunk")?;
    if channels == 0 || rate == 0 {
        return Err("WAV has no valid fmt chunk".into());
    }
    let mut mono: Vec<f32> = Vec::new();
    match (format, bits) {
        (1, 16) => {
            for frame in data.chunks_exact(2 * channels) {
                let sum: f32 = frame
                    .chunks_exact(2)
                    .map(|s| i16::from_le_bytes([s[0], s[1]]) as f32 / 32768.0)
                    .sum();
                mono.push(sum / channels as f32);
            }
        }
        (1, 24) => {
            for frame in data.chunks_exact(3 * channels) {
                let sum: f32 = frame
                    .chunks_exact(3)
                    .map(|s| (i32::from_le_bytes([0, s[0], s[1], s[2]]) >> 8) as f32 / 8_388_608.0)
                    .sum();
                mono.push(sum / channels as f32);
            }
        }
        (3, 32) => {
            for frame in data.chunks_exact(4 * channels) {
                let sum: f32 = frame
                    .chunks_exact(4)
                    .map(|s| f32::from_le_bytes([s[0], s[1], s[2], s[3]]))
                    .sum();
                mono.push(sum / channels as f32);
            }
        }
        _ => {
            return Err(format!(
                "unsupported WAV format (format={format}, bits={bits}); use 16-bit PCM or 32-bit float"
            ))
        }
    }
    Ok(Wav { samples: mono, rate })
}

fn main() {
    let mut args = std::env::args().skip(1);
    let Some(wav_path) = args.next() else {
        eprintln!("usage: transcribe_file <audio.wav> [fa|en]");
        std::process::exit(2);
    };
    let lang = args.next().unwrap_or_else(|| "fa".to_string());

    let manifest_dir = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
    let resources = manifest_dir.join("resources/models");
    let cache = std::env::var("FUTTER_MODELS_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|_| manifest_dir.join("target/futter-test-models"));
    if let Err(e) = prepare_models(&resources, &cache) {
        eprintln!("models: {e}");
        std::process::exit(1);
    }
    let engine = match Engine::load(&cache) {
        Ok(engine) => engine,
        Err(e) => {
            eprintln!("engine: {e}");
            std::process::exit(1);
        }
    };
    println!("model languages: {:?}", engine.languages());

    let wav = match read_wav(Path::new(&wav_path)) {
        Ok(wav) => wav,
        Err(e) => {
            eprintln!("wav: {e}");
            std::process::exit(1);
        }
    };
    let duration = wav.samples.len() as f32 / wav.rate as f32;
    let mut resampler = Resampler::new(wav.rate, 16_000);
    let mut pcm = resampler.push(&wav.samples);
    pcm.extend(resampler.finish());
    println!(
        "audio: {:.2}s at {} Hz -> {} samples at 16 kHz",
        duration,
        wav.rate,
        pcm.len()
    );

    if let Some((detected, p)) = engine.detect_lang(&pcm) {
        println!("tinylid: {detected} ({:.0}%)", p * 100.0);
    }
    let lang = if engine.has_lang(&lang) { lang } else { "fa".to_string() };
    match engine.transcribe(&pcm, &lang) {
        Ok(text) => println!("[{lang}] {text}"),
        Err(e) => {
            eprintln!("transcribe: {e}");
            std::process::exit(1);
        }
    }
}
