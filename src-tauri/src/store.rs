//! On-device settings and history. Everything lives in the app data directory as JSON; nothing is synced.

use serde::{Deserialize, Serialize};
use std::fs;
use std::path::Path;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

static ID_COUNTER: AtomicU64 = AtomicU64::new(0);

pub fn default_shortcut() -> String {
    // Canonical global-hotkey form. On macOS `alt` is Option and `control` is Control.
    "control+alt+space".to_string()
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Settings {
    pub shortcut: String,
    pub onboarding_complete: bool,
    pub autostart: bool,
    /// `None` means the system default input device.
    pub microphone: Option<String>,
    pub last_language: String,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            shortcut: default_shortcut(),
            onboarding_complete: false,
            autostart: true,
            microphone: None,
            last_language: "fa".to_string(),
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HistoryItem {
    pub id: String,
    pub text: String,
    /// Unix time in milliseconds.
    pub created_at: i64,
    pub lang: String,
}

pub fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

pub fn new_id() -> String {
    let n = ID_COUNTER.fetch_add(1, Ordering::Relaxed);
    format!("{}-{}", now_ms(), n)
}

fn write_atomic(path: &Path, bytes: &[u8]) -> Result<(), String> {
    let tmp = path.with_extension("json.part");
    fs::write(&tmp, bytes).map_err(|e| format!("ذخیره‌سازی ممکن نشد: {e}"))?;
    fs::rename(&tmp, path).map_err(|e| format!("ذخیره‌سازی ممکن نشد: {e}"))
}

pub fn load_settings(dir: &Path) -> Settings {
    let path = dir.join("settings.json");
    fs::read(&path)
        .ok()
        .and_then(|bytes| serde_json::from_slice::<Settings>(&bytes).ok())
        .unwrap_or_default()
}

pub fn save_settings(dir: &Path, settings: &Settings) {
    let _ = fs::create_dir_all(dir);
    if let Ok(bytes) = serde_json::to_vec_pretty(settings) {
        let _ = write_atomic(&dir.join("settings.json"), &bytes);
    }
}

pub fn load_history(dir: &Path) -> Vec<HistoryItem> {
    let path = dir.join("history.json");
    let mut items: Vec<HistoryItem> = fs::read(&path)
        .ok()
        .and_then(|bytes| serde_json::from_slice::<Vec<HistoryItem>>(&bytes).ok())
        .unwrap_or_default();
    items.sort_by(|a, b| b.created_at.cmp(&a.created_at));
    items
}

pub fn save_history(dir: &Path, items: &[HistoryItem]) {
    let _ = fs::create_dir_all(dir);
    if let Ok(bytes) = serde_json::to_vec_pretty(items) {
        let _ = write_atomic(&dir.join("history.json"), &bytes);
    }
}
