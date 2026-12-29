//! On-device engine: tinyasr models (en-fa), streaming session, full-context second pass, and tinylid.

use flate2::read::GzDecoder;
use std::fs::File;
use std::io::{self, Write};
use std::path::Path;
use tinyasr::lid::Model as LidModel;
use tinyasr::{Event, Models, Options, Session, Transcription, Word, DEFAULT_BEAM};

/// The en-fa model recognizes Persian and English; each recognition takes exactly one code.
pub const SUPPORTED_LANGS: [&str; 2] = ["fa", "en"];

const MODEL_FILES: [(&str, &str); 4] = [
    ("en-fa.tzf.gz", "en-fa.tzf"),
    ("silero_vad.onnx.gz", "silero_vad.onnx"),
    ("tinypar.tpar.gz", "tinypar.tpar"),
    ("tinylid.bin.gz", "tinylid.bin"),
];

/// Unpacks the bundled `.gz` models once into the app data directory.
pub fn prepare_models(resource_models: &Path, cache_dir: &Path) -> Result<(), String> {
    std::fs::create_dir_all(cache_dir).map_err(|e| format!("پوشه‌ی مدل ساخته نشد: {e}"))?;
    for (gz, out) in MODEL_FILES {
        let dst = cache_dir.join(out);
        if dst.metadata().map(|m| m.len() > 0).unwrap_or(false) {
            continue;
        }
        let src = resource_models.join(gz);
        let file = File::open(&src)
            .map_err(|e| format!("فایل مدل پیدا نشد ({}): {e}", src.display()))?;
        let mut decoder = GzDecoder::new(file);
        let tmp = cache_dir.join(format!("{out}.part"));
        let mut writer =
            File::create(&tmp).map_err(|e| format!("نوشتن مدل در حافظه ممکن نشد: {e}"))?;
        io::copy(&mut decoder, &mut writer)
            .map_err(|e| format!("باز کردن مدل {gz} ممکن نشد: {e}"))?;
        writer.flush().ok();
        drop(writer);
        std::fs::rename(&tmp, &dst).map_err(|e| format!("جابه‌جایی مدل ممکن نشد: {e}"))?;
    }
    Ok(())
}

pub struct Engine {
    models: Models,
    lid: LidModel,
    languages: Vec<String>,
}

impl Engine {
    pub fn load(dir: &Path) -> Result<Self, String> {
        let mut models = Models::load_file(dir.join("en-fa.tzf"), dir.join("silero_vad.onnx"))
            .map_err(|e| format!("بارگذاری مدل گفتار ناموفق بود: {e}"))?;
        if let Err(e) = models.set_para_file(Some(dir.join("tinypar.tpar").as_path())) {
            eprintln!("[futter] tinypar disabled: {e}");
        }
        let threads = std::thread::available_parallelism()
            .map(|n| n.get().min(4))
            .unwrap_or(2) as u32;
        models.set_threads(threads as usize);

        let mut lid = LidModel::from_file(dir.join("tinylid.bin"))
            .map_err(|e| format!("بارگذاری مدل تشخیص زبان ناموفق بود: {e}"))?;
        let vad = std::fs::read(dir.join("silero_vad.onnx"))
            .map_err(|e| format!("خواندن مدل VAD ممکن نشد: {e}"))?;
        lid.set_vad(&vad)
            .map_err(|e| format!("بارگذاری VAD برای تشخیص زبان ممکن نشد: {e}"))?;
        lid.set_threads(threads as usize);

        let languages = models.langs().iter().map(|s| s.to_string()).collect();
        Ok(Self {
            models,
            lid,
            languages,
        })
    }

    pub fn languages(&self) -> &[String] {
        &self.languages
    }

    pub fn has_lang(&self, lang: &str) -> bool {
        self.languages.iter().any(|l| l.eq_ignore_ascii_case(lang))
    }

    /// Live streaming session. Greedy beam keeps the preview fast; final text comes from `transcribe`.
    pub fn session<'a>(&'a self, lang: &str) -> Result<Session<'a>, String> {
        let mut options = Options::default();
        options.beam = 1;
        Session::new(&self.models, lang, options)
    }

    /// Seconds of actual speech as Silero VAD hears it (falls back to total duration).
    pub fn speech_seconds(&self, audio: &[f32]) -> f32 {
        match self.lid.speech_ranges(audio) {
            Some(ranges) => ranges.iter().map(|(s, e)| (e - s) as f32).sum::<f32>() / 16_000.0,
            None => audio.len() as f32 / 16_000.0,
        }
    }

    /// Picks one of the model's languages for the audio, with tinylid on the speech only.
    pub fn detect_lang(&self, audio: &[f32]) -> Option<(String, f32)> {
        self.lid.detect(audio, &SUPPORTED_LANGS)
    }

    /// Second pass: full-context file transcription over the whole recording (beam 4, sliding window).
    pub fn transcribe(&self, audio: &[f32], lang: &str) -> Result<String, String> {
        if audio.is_empty() {
            return Ok(String::new());
        }
        let mut transcription = Transcription::new(&self.models, lang, DEFAULT_BEAM)?;
        let mut words: Vec<Word> = Vec::new();
        for chunk in audio.chunks(16_000 * 5) {
            transcription.push(chunk);
            while let Some(mut piece) = transcription.next() {
                words.append(&mut piece);
            }
        }
        transcription.finish();
        while let Some(mut piece) = transcription.next() {
            words.append(&mut piece);
        }
        Ok(words_to_text(&words))
    }
}

/// Joins tinyasr words the same way the official web demo does: `join` means no space, `\n` words are breaks.
pub fn words_to_text(words: &[Word]) -> String {
    let mut out = String::new();
    for word in words {
        let text = word.text.as_str();
        if text == "\n" || text == "\n\n" {
            if !out.ends_with('\n') {
                out.push('\n');
            }
            if text == "\n\n" && !out.ends_with("\n\n") {
                out.push('\n');
            }
            continue;
        }
        if !out.is_empty() && !word.join && !out.ends_with('\n') {
            out.push(' ');
        }
        out.push_str(text);
    }
    out.trim().to_string()
}

/// Accumulates streaming events into the live preview text.
#[derive(Default)]
pub struct Preview {
    committed: Vec<Word>,
    partial: Vec<Word>,
}

impl Preview {
    pub fn clear(&mut self) {
        self.committed.clear();
        self.partial.clear();
    }

    pub fn apply(&mut self, events: Vec<Event>) {
        for event in events {
            match event {
                Event::Commit(words) => {
                    self.committed.extend(words);
                    self.partial.clear();
                }
                Event::Replace(words) => {
                    self.committed = words;
                    self.partial.clear();
                }
                Event::Partial { open, tail } => {
                    self.partial = open;
                    self.partial.extend(tail);
                }
                Event::Eou { .. } => {}
            }
        }
    }

    pub fn text(&self) -> String {
        let mut all = self.committed.clone();
        all.extend(self.partial.iter().cloned());
        words_to_text(&all)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn w(text: &str, join: bool) -> Word {
        Word { text: text.to_string(), start: 0.0, end: 0.0, join }
    }

    #[test]
    fn joins_words_and_paragraphs() {
        let words = vec![w("سلام", false), w("دنیا", false), w("\n", false), w("Hello", false), w(",", true), w("world", false)];
        assert_eq!(words_to_text(&words), "سلام دنیا\nHello, world");
    }

    #[test]
    fn preview_replaces_partial_and_committed() {
        let mut p = Preview::default();
        p.apply(vec![Event::Partial { open: vec![w("a", false)], tail: vec![w("b", false)] }]);
        assert_eq!(p.text(), "a b");
        p.apply(vec![Event::Commit(vec![w("a", false)])]);
        assert_eq!(p.text(), "a");
        p.apply(vec![Event::Replace(vec![w("x", false), w("y", false)])]);
        assert_eq!(p.text(), "x y");
    }
}
