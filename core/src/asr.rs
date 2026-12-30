use serde_json::{json, Value};
use std::path::Path;
use tinyasr::{Event, Models, Options, Session, Word};

/// Owns one loaded tinyasr model and a resettable live session.
///
/// `Session<'static>` borrows the `Models` allocation that this struct deliberately
/// leaks until `Drop`. The session is always dropped before that allocation.
pub struct AsrEngine {
    models: &'static Models,
    session: Option<Session<'static>>,
    language: String,
}

impl AsrEngine {
    pub fn create(
        model_path: &Path,
        vad_path: &Path,
        para_path: Option<&Path>,
        language: &str,
        threads: usize,
    ) -> Result<Self, String> {
        let mut models = Models::load_file(model_path, vad_path)
            .map_err(|reason| format!("cannot load tinyasr model: {reason}"))?;
        if let Some(para) = para_path {
            if para.exists() {
                models
                    .set_para_file(Some(para))
                    .map_err(|reason| format!("cannot load paragraph model: {reason}"))?;
            }
        }
        models.set_threads(threads.max(1));

        let models: &'static Models = Box::leak(Box::new(models));
        let mut engine = Self {
            models,
            session: None,
            language: language.to_string(),
        };
        engine.start()?;
        Ok(engine)
    }

    /// Starts a fresh utterance with the already loaded model.
    pub fn start(&mut self) -> Result<(), String> {
        let session = Session::new(self.models, &self.language, Options::default())
            .map_err(|reason| format!("cannot start recognition for '{}': {reason}", self.language))?;
        self.session = Some(session);
        Ok(())
    }

    /// Feeds mono 16 kHz float samples in [-1, 1].
    pub fn push(&mut self, samples: &[f32]) -> Result<Vec<Event>, String> {
        let session = self
            .session
            .as_mut()
            .ok_or_else(|| "recognition session is not running".to_string())?;
        Ok(session.push(samples))
    }

    /// Ends the utterance and finalises all remaining text.
    pub fn finish(&mut self) -> Result<Vec<Event>, String> {
        let Some(session) = self.session.as_mut() else {
            return Ok(Vec::new());
        };
        let events = session.finish();
        self.session = None;
        Ok(events)
    }

    pub fn model_languages(&self) -> Vec<String> {
        self.models.langs().into_iter().map(str::to_string).collect()
    }
}

impl Drop for AsrEngine {
    fn drop(&mut self) {
        // The session has a 'static borrow into models; take it before freeing.
        let _ = self.session.take();
        unsafe {
            drop(Box::from_raw(self.models as *const Models as *mut Models));
        }
    }
}

fn words_json(words: &[Word]) -> Value {
    Value::Array(
        words
            .iter()
            .map(|word| {
                json!({
                    "text": word.text,
                    "start": word.start,
                    "end": word.end,
                    "join": word.join
                })
            })
            .collect(),
    )
}

pub fn event_json(event: &Event) -> String {
    let value = match event {
        Event::Commit(words) => json!({"type": "commit", "words": words_json(words)}),
        Event::Replace(words) => json!({"type": "replace", "words": words_json(words)}),
        Event::Partial { open, tail } => json!({
            "type": "partial",
            "open": words_json(open),
            "tail": words_json(tail)
        }),
        Event::Eou { at, p } => json!({"type": "eou", "at": at, "p": p}),
    };
    value.to_string()
}

pub fn events_json(events: &[Event]) -> Vec<String> {
    events.iter().map(event_json).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn serializes_stream_events() {
        let word = Word {
            text: "hello".into(),
            start: 0.1,
            end: 0.4,
            join: false,
        };
        let commit = event_json(&Event::Commit(vec![word.clone()]));
        assert!(commit.contains("\"type\":\"commit\""));
        assert!(commit.contains("\"text\":\"hello\""));

        let partial = event_json(&Event::Partial {
            open: vec![word.clone()],
            tail: vec![word],
        });
        assert!(partial.contains("\"open\""));
        assert!(partial.contains("\"tail\""));
    }
}
