//! FUtter — offline push-to-talk dictation.
//! Flow: global shortcut -> cpal microphone (16 kHz mono f32) -> tinyasr streaming preview + live language
//! detection (tinylid) -> on release: tinyasr full-context second pass -> history + clipboard paste/restore.

pub mod audio;
pub mod engine;
mod paste;
mod store;

use serde_json::json;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::RecvTimeoutError;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use store::{HistoryItem, Settings};
use tauri::menu::{Menu, MenuItem};
use tauri::tray::TrayIconBuilder;
#[cfg(not(target_os = "macos"))]
use tauri::tray::{MouseButton, MouseButtonState, TrayIconEvent};
use tauri::window::{Effect, EffectState, EffectsBuilder};
use tauri::{AppHandle, Emitter, Manager, PhysicalPosition, State, WindowEvent};
use tauri_plugin_autostart::{MacosLauncher, ManagerExt as AutostartExt};
use tauri_plugin_global_shortcut::{GlobalShortcutExt, Shortcut, ShortcutEvent, ShortcutState};

const FLOAT_WIDTH: f64 = 460.0;
const FLOAT_HEIGHT: f64 = 200.0;
/// Gap above the taskbar / Dock (on top of the monitor's work area, which already excludes them).
const FLOAT_BOTTOM_MARGIN: f64 = 20.0;
const BATCH_SAMPLES: usize = 640; // 40 ms at 16 kHz

struct AppState {
    data_dir: PathBuf,
    settings: Mutex<Settings>,
    history: Mutex<Vec<HistoryItem>>,
    engine: Mutex<Option<Arc<engine::Engine>>>,
    engine_error: Mutex<Option<String>>,
    engine_loading: AtomicBool,
    shortcut_error: Mutex<Option<String>>,
    active: Mutex<Option<Arc<RecordingCtx>>>,
}

struct RecordingCtx {
    stop: AtomicBool,
}

#[derive(serde::Serialize)]
#[serde(rename_all = "camelCase")]
struct Bootstrap {
    platform: &'static str,
    settings: Settings,
    history: Vec<HistoryItem>,
    devices: Vec<String>,
    engine_ready: bool,
    engine_error: Option<String>,
    shortcut_error: Option<String>,
    accessibility: bool,
    version: &'static str,
    default_shortcut: String,
}

pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| {
            show_main(app);
        }))
        .plugin(tauri_plugin_global_shortcut::Builder::new().build())
        .plugin(tauri_plugin_autostart::init(
            MacosLauncher::LaunchAgent,
            Some(vec!["--autostart"]),
        ))
        .setup(|app| {
            let handle = app.handle().clone();
            #[cfg(target_os = "macos")]
            app.set_activation_policy(tauri::ActivationPolicy::Accessory);

            let data_dir = app
                .path()
                .app_data_dir()
                .unwrap_or_else(|_| PathBuf::from("."));
            let _ = std::fs::create_dir_all(&data_dir);
            let settings = store::load_settings(&data_dir);
            let history = store::load_history(&data_dir);

            app.manage(AppState {
                data_dir,
                settings: Mutex::new(settings.clone()),
                history: Mutex::new(history),
                engine: Mutex::new(None),
                engine_error: Mutex::new(None),
                engine_loading: AtomicBool::new(false),
                shortcut_error: Mutex::new(None),
                active: Mutex::new(None),
            });

            apply_main_effects(&handle);
            setup_float(&handle);
            setup_tray(&handle)?;
            setup_close_handler(&handle);

            // Register the saved shortcut; if it is taken, fall back to the platform default.
            let shortcuts = handle.global_shortcut();
            let mut active_shortcut = settings.shortcut.clone();
            if shortcuts
                .on_shortcut(active_shortcut.as_str(), shortcut_handler)
                .is_err()
            {
                let fallback = store::default_shortcut();
                if active_shortcut != fallback
                    && shortcuts
                        .on_shortcut(fallback.as_str(), shortcut_handler)
                        .is_ok()
                {
                    let state = handle.state::<AppState>();
                    active_shortcut = fallback.clone();
                    *state.shortcut_error.lock().unwrap_or_else(|e| e.into_inner()) = Some(
                        "شورتکات ذخیره‌شده در دسترس نبود (با سیستم یا برنامه‌ی دیگری تداخل داشت) و به پیش‌فرض برگشت."
                            .to_string(),
                    );
                    let mut stored = state.settings.lock().unwrap_or_else(|e| e.into_inner());
                    stored.shortcut = active_shortcut.clone();
                    store::save_settings(&state.data_dir, &stored);
                } else {
                    eprintln!("[futter] could not register shortcut {active_shortcut}");
                    let state = handle.state::<AppState>();
                    *state.shortcut_error.lock().unwrap_or_else(|e| e.into_inner()) = Some(
                        "شورتکات پیش‌فرض با سیستم یا برنامه‌ی دیگری تداخل دارد؛ لطفاً در تنظیمات یک شورتکات دیگر انتخاب کنید."
                            .to_string(),
                    );
                }
            }

            if settings.onboarding_complete && settings.autostart {
                let _ = set_autostart_actual(&handle, true);
            }

            spawn_engine_load(handle.clone());

            // At login the app starts silently in the tray; a normal launch opens the window.
            let launched_at_login = std::env::args().any(|a| a == "--autostart");
            let show = !settings.onboarding_complete || !launched_at_login;
            if show {
                if let Some(window) = app.get_webview_window("main") {
                    let _ = window.show();
                    let _ = window.set_focus();
                }
            }
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            bootstrap,
            set_shortcut,
            pause_shortcut,
            resume_shortcut,
            set_autostart,
            set_microphone,
            probe_microphone,
            complete_onboarding,
            delete_history,
            clear_history,
            copy_text,
            retry_engine,
            minimize_main,
            hide_main,
            quit_app,
            open_accessibility_settings,
            check_accessibility
        ])
        .build(tauri::generate_context!())
        .expect("error while building FUtter")
        .run(|_app, _event| {});
}

// ---------------------------------------------------------------- commands

#[tauri::command]
fn bootstrap(state: State<'_, AppState>) -> Bootstrap {
    let settings = state.settings.lock().unwrap_or_else(|e| e.into_inner()).clone();
    let history = state.history.lock().unwrap_or_else(|e| e.into_inner()).clone();
    let engine_ready = state.engine.lock().unwrap_or_else(|e| e.into_inner()).is_some();
    let engine_error = state.engine_error.lock().unwrap_or_else(|e| e.into_inner()).clone();
    let shortcut_error = state
        .shortcut_error
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .clone();
    Bootstrap {
        platform: if cfg!(target_os = "macos") { "macos" } else { "windows" },
        settings,
        history,
        devices: audio::list_devices(),
        engine_ready,
        engine_error,
        shortcut_error,
        accessibility: paste::accessibility_granted(),
        version: env!("CARGO_PKG_VERSION"),
        default_shortcut: store::default_shortcut(),
    }
}

#[tauri::command]
fn set_shortcut(
    app: AppHandle,
    state: State<'_, AppState>,
    shortcut: String,
) -> Result<String, String> {
    use std::str::FromStr;
    let parsed = Shortcut::from_str(shortcut.trim()).map_err(|_| {
        "شورتکات معتبر نیست؛ از کلیدهای اصلاح‌کننده و یک کلید اصلی استفاده کنید.".to_string()
    })?;
    let canonical = parsed.into_string();
    let old = state
        .settings
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .shortcut
        .clone();
    if canonical == old {
        return Ok(canonical);
    }

    let shortcuts = app.global_shortcut();
    let _ = shortcuts.unregister(old.as_str());
    match shortcuts.on_shortcut(canonical.as_str(), shortcut_handler) {
        Ok(()) => {
            {
                let mut stored = state.settings.lock().unwrap_or_else(|e| e.into_inner());
                stored.shortcut = canonical.clone();
                store::save_settings(&state.data_dir, &stored);
            }
            *state.shortcut_error.lock().unwrap_or_else(|e| e.into_inner()) = None;
            Ok(canonical)
        }
        Err(e) => {
            let _ = shortcuts.on_shortcut(old.as_str(), shortcut_handler);
            Err(format!(
                "این شورتکات با سیستم یا برنامه‌ی دیگری تداخل دارد و ثبت نشد. ({e})"
            ))
        }
    }
}

#[tauri::command]
fn pause_shortcut(app: AppHandle, state: State<'_, AppState>) -> Result<(), String> {
    let shortcut = state
        .settings
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .shortcut
        .clone();
    app.global_shortcut()
        .unregister(shortcut.as_str())
        .map_err(|e| e.to_string())
}

#[tauri::command]
fn resume_shortcut(app: AppHandle, state: State<'_, AppState>) -> Result<(), String> {
    let shortcut = state
        .settings
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .shortcut
        .clone();
    app.global_shortcut()
        .on_shortcut(shortcut.as_str(), shortcut_handler)
        .map_err(|e| e.to_string())
}

#[tauri::command]
fn set_autostart(
    app: AppHandle,
    state: State<'_, AppState>,
    enabled: bool,
) -> Result<bool, String> {
    set_autostart_actual(&app, enabled)?;
    {
        let mut stored = state.settings.lock().unwrap_or_else(|e| e.into_inner());
        stored.autostart = enabled;
        store::save_settings(&state.data_dir, &stored);
    }
    Ok(enabled)
}

#[tauri::command]
fn set_microphone(
    state: State<'_, AppState>,
    device: Option<String>,
) -> Result<Option<String>, String> {
    let normalized = device
        .map(|d| d.trim().to_string())
        .filter(|d| !d.is_empty());
    {
        let mut stored = state.settings.lock().unwrap_or_else(|e| e.into_inner());
        stored.microphone = normalized.clone();
        store::save_settings(&state.data_dir, &stored);
    }
    Ok(normalized)
}

#[tauri::command]
async fn probe_microphone(device: Option<String>) -> Result<String, String> {
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let _ = tx.send(audio::probe(device));
    });
    rx.recv().map_err(|e| e.to_string())?
}

#[tauri::command]
fn complete_onboarding(app: AppHandle, state: State<'_, AppState>) -> Result<(), String> {
    let autostart = {
        let mut stored = state.settings.lock().unwrap_or_else(|e| e.into_inner());
        stored.onboarding_complete = true;
        stored.autostart
    };
    if autostart {
        let _ = set_autostart_actual(&app, true);
    }
    let stored = state.settings.lock().unwrap_or_else(|e| e.into_inner());
    store::save_settings(&state.data_dir, &stored);
    Ok(())
}

#[tauri::command]
fn delete_history(app: AppHandle, state: State<'_, AppState>, id: String) -> Vec<HistoryItem> {
    let list = {
        let mut history = state.history.lock().unwrap_or_else(|e| e.into_inner());
        history.retain(|item| item.id != id);
        store::save_history(&state.data_dir, &history);
        history.clone()
    };
    let _ = app.emit("history-updated", &list);
    list
}

#[tauri::command]
fn clear_history(app: AppHandle, state: State<'_, AppState>) -> Vec<HistoryItem> {
    let list = {
        let mut history = state.history.lock().unwrap_or_else(|e| e.into_inner());
        history.clear();
        store::save_history(&state.data_dir, &history);
        history.clone()
    };
    let _ = app.emit("history-updated", &list);
    list
}

#[tauri::command]
fn copy_text(app: AppHandle, text: String) -> Result<(), String> {
    paste::copy_text(&text)?;
    let _ = app.emit_to("main", "toast", json!({"text": "کپی شد", "kind": "ok"}));
    Ok(())
}

#[tauri::command]
fn retry_engine(app: AppHandle, state: State<'_, AppState>) -> Result<(), String> {
    *state.engine_error.lock().unwrap_or_else(|e| e.into_inner()) = None;
    spawn_engine_load(app);
    Ok(())
}

#[tauri::command]
fn minimize_main(app: AppHandle) {
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.minimize();
    }
}

#[tauri::command]
fn hide_main(app: AppHandle) {
    hide_main_impl(&app);
}

#[tauri::command]
fn quit_app(app: AppHandle) {
    quit(&app);
}

#[tauri::command]
fn open_accessibility_settings() -> Result<(), String> {
    paste::open_accessibility_settings()
}

#[tauri::command]
fn check_accessibility() -> bool {
    paste::accessibility_granted()
}

// ---------------------------------------------------------------- engine

fn find_models_dir(app: &AppHandle) -> Result<PathBuf, String> {
    let rel = "resources/models/en-fa.tzf.gz";
    let mut candidates: Vec<PathBuf> = Vec::new();
    if let Ok(path) = app.path().resolve(rel, tauri::path::BaseDirectory::Resource) {
        candidates.push(path);
    }
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            candidates.push(dir.join("resources/models/en-fa.tzf.gz"));
            candidates.push(dir.join("resources/resources/models/en-fa.tzf.gz"));
            if let Some(contents) = dir.parent() {
                candidates.push(contents.join("Resources/resources/models/en-fa.tzf.gz"));
                candidates.push(contents.join("Resources/models/en-fa.tzf.gz"));
            }
        }
    }
    candidates.push(PathBuf::from(env!("CARGO_MANIFEST_DIR")).join(rel));

    for candidate in candidates {
        if candidate.exists() {
            if let Some(dir) = candidate.parent() {
                let complete = ["silero_vad.onnx.gz", "tinypar.tpar.gz", "tinylid.bin.gz"]
                    .iter()
                    .all(|name| dir.join(name).exists());
                if complete {
                    return Ok(dir.to_path_buf());
                }
            }
        }
    }
    Err("فایل‌های مدل در منابع برنامه پیدا نشدند. نصب را دوباره انجام دهید.".to_string())
}

fn spawn_engine_load(app: AppHandle) {
    if app
        .state::<AppState>()
        .engine_loading
        .swap(true, Ordering::SeqCst)
    {
        return;
    }
    std::thread::spawn(move || {
        let state = app.state::<AppState>();
        let result = (|| -> Result<engine::Engine, String> {
            let resource_models = find_models_dir(&app)?;
            let cache = state.data_dir.join("models");
            engine::prepare_models(&resource_models, &cache)?;
            engine::Engine::load(&cache)
        })();
        match result {
            Ok(loaded) => {
                *state.engine.lock().unwrap_or_else(|e| e.into_inner()) = Some(Arc::new(loaded));
                *state.engine_error.lock().unwrap_or_else(|e| e.into_inner()) = None;
                let _ = app.emit("engine-ready", json!({"ok": true}));
            }
            Err(error) => {
                eprintln!("[futter] engine load failed: {error}");
                *state.engine_error.lock().unwrap_or_else(|e| e.into_inner()) =
                    Some(error.clone());
                let _ = app.emit("engine-ready", json!({"ok": false, "error": error}));
            }
        }
        state.engine_loading.store(false, Ordering::SeqCst);
    });
}

fn set_autostart_actual(app: &AppHandle, enabled: bool) -> Result<(), String> {
    if cfg!(debug_assertions) {
        // Avoid registering a debug binary as a login item during development.
        return Ok(());
    }
    if enabled {
        app.autolaunch()
            .enable()
            .map_err(|e| format!("فعال‌سازی اجرای خودکار ممکن نشد: {e}"))
    } else {
        app.autolaunch()
            .disable()
            .map_err(|e| format!("غیرفعال‌سازی اجرای خودکار ممکن نشد: {e}"))
    }
}

// ---------------------------------------------------------------- shortcut / recording

fn shortcut_handler(app: &AppHandle, _shortcut: &Shortcut, event: ShortcutEvent) {
    match event.state {
        ShortcutState::Pressed => start_recording(app),
        ShortcutState::Released => stop_recording(app),
    }
}

fn start_recording(app: &AppHandle) {
    let state = app.state::<AppState>();
    let engine = state.engine.lock().unwrap_or_else(|e| e.into_inner()).clone();
    let Some(engine) = engine else {
        let handle = app.clone();
        std::thread::spawn(move || {
            show_notice(
                &handle,
                "مدل هنوز آماده نیست",
                "چند لحظه بعد دوباره امتحان کنید",
                Duration::from_millis(1700),
            );
        });
        return;
    };

    let settings = state.settings.lock().unwrap_or_else(|e| e.into_inner()).clone();
    let ctx = Arc::new(RecordingCtx {
        stop: AtomicBool::new(false),
    });
    {
        let mut active = state.active.lock().unwrap_or_else(|e| e.into_inner());
        if active.is_some() {
            return;
        }
        *active = Some(ctx.clone());
    }

    let lang = if engine.has_lang(&settings.last_language) {
        settings.last_language.clone()
    } else {
        "fa".to_string()
    };
    show_float_listening(app, &lang);

    let handle = app.clone();
    let worker_ctx = ctx.clone();
    std::thread::spawn(move || {
        record_worker(
            handle,
            worker_ctx,
            engine,
            settings.microphone,
            lang,
        );
    });
}

fn stop_recording(app: &AppHandle) {
    let state = app.state::<AppState>();
    let active = state.active.lock().unwrap_or_else(|e| e.into_inner());
    if let Some(ctx) = active.as_ref() {
        ctx.stop.store(true, Ordering::SeqCst);
    }
}

#[allow(clippy::too_many_arguments)]
fn process_chunk<'a>(
    app: &AppHandle,
    engine: &'a engine::Engine,
    session: &mut tinyasr::Session<'a>,
    session_lang: &mut String,
    preview: &mut engine::Preview,
    pcm: &mut Vec<f32>,
    pending: &mut Vec<f32>,
    lid_step: &mut usize,
    last_level: &mut Instant,
    last_preview: &mut Instant,
    last_text: &mut String,
    chunk: Vec<f32>,
) {
    if last_level.elapsed() >= Duration::from_millis(28) {
        let level = audio::rms_level(&chunk);
        let _ = app.emit_to("float", "audio_level", json!({"level": level}));
        *last_level = Instant::now();
    }

    pcm.extend_from_slice(&chunk);
    pending.extend_from_slice(&chunk);
    while pending.len() >= BATCH_SAMPLES {
        let batch: Vec<f32> = pending.drain(..BATCH_SAMPLES).collect();
        preview.apply(session.push(&batch));
    }

    let text = preview.text();
    if text != *last_text && last_preview.elapsed() >= Duration::from_millis(55) {
        let _ = app.emit_to("float", "preview", json!({"text": &text, "lang": &*session_lang}));
        *last_text = text;
        *last_preview = Instant::now();
    }

    // tinylid on the speech heard so far: switch the streaming language only on a confident change.
    const LID_AT: [(f32, f32); 3] = [(1.0, 0.85), (2.0, 0.75), (5.0, 0.6)];
    while *lid_step < LID_AT.len() {
        let (seconds, min_p) = LID_AT[*lid_step];
        if engine.speech_seconds(pcm) < seconds {
            break;
        }
        *lid_step += 1;
        if let Some((detected, p)) = engine.detect_lang(pcm) {
            if p >= min_p && !detected.eq_ignore_ascii_case(session_lang) && engine.has_lang(&detected) {
                if let Ok(mut new_session) = engine.session(&detected) {
                    let mut new_preview = engine::Preview::default();
                    for block in pcm.chunks(BATCH_SAMPLES) {
                        new_preview.apply(new_session.push(block));
                    }
                    *session = new_session;
                    *session_lang = detected.clone();
                    *preview = new_preview;
                    *last_text = String::new();
                    let _ = app.emit_to(
                        "float",
                        "preview",
                        json!({"text": preview.text(), "lang": &detected}),
                    );
                    let _ = app.emit_to(
                        "float",
                        "float-state",
                        json!({"mode": "listening", "lang": &detected}),
                    );
                    save_last_lang(app, &detected);
                }
            }
        }
    }
}

fn record_worker(
    app: AppHandle,
    ctx: Arc<RecordingCtx>,
    engine: Arc<engine::Engine>,
    microphone: Option<String>,
    initial_lang: String,
) {
    let mut lang = if engine.has_lang(&initial_lang) {
        initial_lang
    } else {
        "fa".to_string()
    };

    let (tx, rx) = std::sync::mpsc::sync_channel::<Vec<f32>>(64);
    let capture = match audio::start_capture(microphone, tx) {
        Ok(capture) => capture,
        Err(error) => {
            fail_recording(&app, &ctx, "میکروفون در دسترس نیست", &error);
            return;
        }
    };

    let mut session = match engine.session(&lang) {
        Ok(session) => session,
        Err(error) => {
            fail_recording(&app, &ctx, "آماده‌سازی تبدیل گفتار ناموفق بود", &error);
            return;
        }
    };

    let mut preview = engine::Preview::default();
    let mut pcm: Vec<f32> = Vec::new();
    let mut pending: Vec<f32> = Vec::new();
    let mut lid_step = 0usize;
    let mut last_level = Instant::now() - Duration::from_secs(1);
    let mut last_preview = Instant::now() - Duration::from_secs(1);
    let mut last_text = String::new();

    loop {
        let stopping = ctx.stop.load(Ordering::SeqCst);
        let wait = if stopping {
            Duration::from_millis(0)
        } else {
            Duration::from_millis(12)
        };
        match rx.recv_timeout(wait) {
            Ok(chunk) => process_chunk(
                &app,
                &engine,
                &mut session,
                &mut lang,
                &mut preview,
                &mut pcm,
                &mut pending,
                &mut lid_step,
                &mut last_level,
                &mut last_preview,
                &mut last_text,
                chunk,
            ),
            Err(RecvTimeoutError::Timeout) => {
                if ctx.stop.load(Ordering::SeqCst) {
                    break;
                }
            }
            Err(RecvTimeoutError::Disconnected) => break,
        }
    }

    drop(capture.stream);
    while let Ok(chunk) = rx.try_recv() {
        process_chunk(
            &app,
            &engine,
            &mut session,
            &mut lang,
            &mut preview,
            &mut pcm,
            &mut pending,
            &mut lid_step,
            &mut last_level,
            &mut last_preview,
            &mut last_text,
            chunk,
        );
    }
    if !pending.is_empty() {
        preview.apply(session.push(&pending));
        pending.clear();
    }
    preview.apply(session.finish());

    let streaming_text = preview.text();
    let stream_lang = lang.clone();

    let duration_secs = pcm.len() as f32 / 16_000.0;
    if duration_secs < 0.35 {
        hide_float(&app);
        clear_active(&app, &ctx);
        return;
    }

    drop(session);

    // Prefer the language tinylid is confident about for the final pass; otherwise keep the streaming one.
    let final_lang = match engine.detect_lang(&pcm) {
        Some((detected, p)) if p >= 0.55 && engine.has_lang(&detected) => detected,
        _ => stream_lang,
    };

    let _ = app.emit_to(
        "float",
        "preview",
        json!({"text": &streaming_text, "lang": &final_lang}),
    );
    let _ = app.emit_to(
        "float",
        "float-state",
        json!({"mode": "finalizing", "lang": &final_lang}),
    );

    // Second pass: full-context transcription of the whole recording.
    let second = engine.transcribe(&pcm, &final_lang);
    let mut final_text = match &second {
        Ok(text) if !text.trim().is_empty() => text.trim().to_string(),
        _ => String::new(),
    };
    if let Err(error) = &second {
        eprintln!("[futter] second pass failed: {error}");
    }
    if final_text.is_empty() && !streaming_text.trim().is_empty() {
        final_text = streaming_text.trim().to_string();
    }

    if final_text.is_empty() {
        let _ = app.emit_to(
            "float",
            "float-state",
            json!({"mode": "notice", "text": "متنی شنیده نشد", "detail": ""}),
        );
        std::thread::sleep(Duration::from_millis(1300));
        if let Some(window) = app.get_webview_window("float") {
            let _ = window.hide();
        }
        clear_active(&app, &ctx);
        return;
    }

    save_last_lang(&app, &final_lang);

    let item = HistoryItem {
        id: store::new_id(),
        text: final_text.clone(),
        created_at: store::now_ms(),
        lang: final_lang.clone(),
    };
    let history = {
        let state = app.state::<AppState>();
        let mut stored = state.history.lock().unwrap_or_else(|e| e.into_inner());
        stored.insert(0, item);
        store::save_history(&state.data_dir, &stored);
        stored.clone()
    };
    let _ = app.emit("history-updated", &history);

    let _ = app.emit_to(
        "float",
        "preview",
        json!({"text": &final_text, "lang": &final_lang, "final": true}),
    );

    match paste::deliver(&final_text) {
        Ok(()) => {
            let _ = app.emit_to("float", "float-state", json!({"mode": "hidden"}));
            std::thread::sleep(Duration::from_millis(260));
            if let Some(window) = app.get_webview_window("float") {
                let _ = window.hide();
            }
        }
        Err(error) => {
            eprintln!("[futter] paste failed: {error}");
            let _ = app.emit_to(
                "float",
                "float-state",
                json!({"mode": "notice", "text": "متن در کلیپ‌بورد ماند", "detail": "پیست خودکار ممکن نشد"}),
            );
            let _ = app.emit(
                "toast",
                json!({"text": "متن در کلیپ‌بورد کپی شد؛ پیست خودکار ممکن نشد.", "kind": "warn"}),
            );
            std::thread::sleep(Duration::from_millis(1900));
            if let Some(window) = app.get_webview_window("float") {
                let _ = window.hide();
            }
        }
    }

    clear_active(&app, &ctx);
}

fn save_last_lang(app: &AppHandle, lang: &str) {
    let state = app.state::<AppState>();
    let mut stored = state.settings.lock().unwrap_or_else(|e| e.into_inner());
    if stored.last_language != lang {
        stored.last_language = lang.to_string();
        store::save_settings(&state.data_dir, &stored);
    }
}

fn clear_active(app: &AppHandle, ctx: &Arc<RecordingCtx>) {
    let state = app.state::<AppState>();
    let mut active = state.active.lock().unwrap_or_else(|e| e.into_inner());
    if active
        .as_ref()
        .map(|current| Arc::ptr_eq(current, ctx))
        .unwrap_or(false)
    {
        *active = None;
    }
}

fn hide_float(app: &AppHandle) {
    let _ = app.emit_to("float", "float-state", json!({"mode": "hidden"}));
    std::thread::sleep(Duration::from_millis(180));
    if let Some(window) = app.get_webview_window("float") {
        let _ = window.hide();
    }
}

fn fail_recording(app: &AppHandle, ctx: &Arc<RecordingCtx>, title: &str, detail: &str) {
    eprintln!("[futter] {title}: {detail}");
    let _ = app.emit("toast", json!({"text": detail, "kind": "error"}));
    let _ = app.emit_to(
        "float",
        "float-state",
        json!({"mode": "notice", "text": title, "detail": detail}),
    );
    std::thread::sleep(Duration::from_millis(2300));
    if let Some(window) = app.get_webview_window("float") {
        let _ = window.hide();
    }
    clear_active(app, ctx);
}

// ---------------------------------------------------------------- floating window

fn position_float(app: &AppHandle) {
    let Some(window) = app.get_webview_window("float") else {
        return;
    };
    let monitor = window
        .cursor_position()
        .ok()
        .and_then(|cursor| window.monitor_from_point(cursor.x, cursor.y).ok().flatten())
        .or_else(|| window.primary_monitor().ok().flatten());
    if let Some(monitor) = monitor {
        let scale = monitor.scale_factor();
        // Prefer the work area: it already leaves out the taskbar on Windows and the Dock / menu bar on macOS.
        let area = monitor.work_area();
        let (origin_x, origin_y, area_width, area_height) = if area.size.width > 0 && area.size.height > 0 {
            (area.position.x, area.position.y, area.size.width, area.size.height)
        } else {
            let size = monitor.size();
            let origin = monitor.position();
            (origin.x, origin.y, size.width, size.height)
        };
        let width = FLOAT_WIDTH * scale;
        let height = FLOAT_HEIGHT * scale;
        let x = origin_x as f64 + (area_width as f64 - width) / 2.0;
        let y = origin_y as f64 + area_height as f64 - height - FLOAT_BOTTOM_MARGIN * scale;
        let _ = window.set_position(PhysicalPosition::new(x.round() as i32, y.round() as i32));
    }
}

fn show_float_listening(app: &AppHandle, lang: &str) {
    position_float(app);
    if let Some(window) = app.get_webview_window("float") {
        let _ = window.set_always_on_top(true);
        let _ = window.show();
    }
    let _ = app.emit_to("float", "preview", json!({"text": "", "lang": lang, "final": false}));
    let _ = app.emit_to("float", "audio_level", json!({"level": 0.0}));
    let _ = app.emit_to("float", "float-state", json!({"mode": "listening", "lang": lang}));
}

fn show_notice(app: &AppHandle, title: &str, detail: &str, hold: Duration) {
    position_float(app);
    if let Some(window) = app.get_webview_window("float") {
        let _ = window.set_always_on_top(true);
        let _ = window.show();
    }
    let _ = app.emit_to(
        "float",
        "float-state",
        json!({"mode": "notice", "text": title, "detail": detail}),
    );
    std::thread::sleep(hold);
    if let Some(window) = app.get_webview_window("float") {
        let _ = window.hide();
    }
}

// ---------------------------------------------------------------- windows, tray, effects

fn setup_float(app: &AppHandle) {
    if let Some(window) = app.get_webview_window("float") {
        let _ = window.set_always_on_top(true);
        let _ = window.set_visible_on_all_workspaces(true);
        let _ = window.set_skip_taskbar(true);
        let _ = window.set_focusable(false);
    }
}

fn setup_close_handler(app: &AppHandle) {
    if let Some(window) = app.get_webview_window("main") {
        let window_handle = window.clone();
        window.on_window_event(move |event| {
            if let WindowEvent::CloseRequested { api, .. } = event {
                api.prevent_close();
                let _ = window_handle.hide();
            }
        });
    }
}

fn setup_tray(app: &AppHandle) -> tauri::Result<()> {
    let open_item = MenuItem::with_id(app, "open", "باز کردن", true, None::<&str>)?;
    let quit_item = MenuItem::with_id(app, "quit", "خروج", true, None::<&str>)?;
    let menu = Menu::with_items(app, &[&open_item, &quit_item])?;

    let mut builder = TrayIconBuilder::with_id("futter-tray")
        .menu(&menu)
        // macOS menu bar icons open their menu on a click; Windows tray icons open the app on left click.
        .show_menu_on_left_click(cfg!(target_os = "macos"))
        .tooltip("FUtter")
        .on_menu_event(|app, event| match event.id().as_ref() {
            "open" => show_main(app),
            "quit" => quit(app),
            _ => {}
        })
        .on_tray_icon_event(|tray, event| {
            #[cfg(not(target_os = "macos"))]
            if let TrayIconEvent::Click {
                button: MouseButton::Left,
                button_state: MouseButtonState::Up,
                ..
            } = event
            {
                show_main(tray.app_handle());
            }
            #[cfg(target_os = "macos")]
            let _ = (tray, event);
        });
    if let Some(icon) = app.default_window_icon() {
        builder = builder.icon(icon.clone());
    }
    builder.build(app)?;
    Ok(())
}

fn show_main(app: &AppHandle) {
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.unminimize();
        let _ = window.show();
        let _ = window.set_focus();
        // Windows can throttle hidden webviews, so ask the UI to pull fresh state whenever it is shown again.
        let _ = app.emit_to("main", "refresh", json!({}));
    }
}

fn hide_main_impl(app: &AppHandle) {
    if let Some(window) = app.get_webview_window("main") {
        let _ = window.hide();
    }
}

fn quit(app: &AppHandle) {
    app.exit(0);
}

fn apply_main_effects(app: &AppHandle) {
    let Some(window) = app.get_webview_window("main") else {
        return;
    };

    #[cfg(target_os = "macos")]
    {
        let major = macos_major_version();
        let liquid = major >= 26
            && window
                .set_effects(
                    EffectsBuilder::new()
                        .effect(Effect::LiquidGlassRegular)
                        .state(EffectState::Active)
                        .radius(26.0)
                        .interactive(major >= 27)
                        .build(),
                )
                .is_ok();
        if !liquid {
            // macOS 11-25 (or if Liquid Glass is unavailable): native HUD vibrancy material.
            if let Err(error) = window.set_effects(
                EffectsBuilder::new()
                    .effect(Effect::HudWindow)
                    .state(EffectState::Active)
                    .radius(18.0)
                    .build(),
            ) {
                eprintln!("[futter] window effect failed: {error}");
            }
        }
    }

    #[cfg(windows)]
    {
        let builder = EffectsBuilder::new()
            .effect(Effect::MicaDark)
            .radius(24.0)
            .color(tauri::window::Color(10, 11, 16, 190));
        if let Err(error) = window.set_effects(builder.build()) {
            eprintln!("[futter] window effect failed: {error}");
        }
    }

    #[cfg(not(any(target_os = "macos", windows)))]
    {
        let _ = (window, Effect::MicaDark, EffectState::Active);
    }
}

#[cfg(target_os = "macos")]
fn macos_major_version() -> u32 {
    let output = std::process::Command::new("/usr/bin/sw_vers")
        .arg("-productVersion")
        .output();
    output
        .ok()
        .and_then(|out| String::from_utf8(out.stdout).ok())
        .and_then(|text| {
            text.trim()
                .split('.')
                .next()
                .and_then(|major| major.parse::<u32>().ok())
        })
        .unwrap_or(14)
}
