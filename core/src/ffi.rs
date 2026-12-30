#![allow(clippy::missing_safety_doc)]

use crate::asr::{events_json, AsrEngine};
use crate::catalog::CATALOG_JSON;
use crate::download::prepare_asset;
use std::cell::RefCell;
use std::ffi::{c_char, c_void, CStr, CString};
use std::path::Path;
use std::ptr;
use std::sync::{Mutex, OnceLock};

thread_local! {
    static LAST_ERROR: RefCell<Option<CString>> = const { RefCell::new(None) };
}

fn set_last_error(message: impl Into<String>) {
    let mut message = message.into();
    if message.contains('\0') {
        message = message.replace('\0', " ");
    }
    LAST_ERROR.with(|slot| {
        *slot.borrow_mut() = CString::new(message).ok();
    });
}

fn clear_last_error() {
    LAST_ERROR.with(|slot| {
        *slot.borrow_mut() = None;
    });
}

/// Most recent error on the calling thread. The pointer is valid until the next
/// FUtter call on the same thread.
#[no_mangle]
pub extern "C" fn futter_last_error() -> *const c_char {
    LAST_ERROR.with(|slot| {
        slot.borrow()
            .as_ref()
            .map_or(ptr::null(), |message| message.as_ptr())
    })
}

fn catalog_c_string() -> &'static CStr {
    static CATALOG: OnceLock<Box<CStr>> = OnceLock::new();
    CATALOG.get_or_init(|| CString::new(CATALOG_JSON).expect("catalog has no NUL").into_boxed_c_str())
}

/// UTF-8 JSON model catalog. The returned pointer is static and must not be freed.
#[no_mangle]
pub extern "C" fn futter_catalog_json() -> *const c_char {
    catalog_c_string().as_ptr()
}

/// Shared-library ABI version.
#[no_mangle]
pub extern "C" fn futter_core_abi_version() -> u32 {
    crate::CORE_ABI_VERSION
}

/// Version of the linked tinyasr runtime.
#[no_mangle]
pub extern "C" fn futter_tinyasr_version() -> u32 {
    crate::tinyasr_abi_version()
}

unsafe fn c_path<'a>(value: *const c_char, name: &str) -> Result<&'a str, String> {
    if value.is_null() {
        return Err(format!("{name} is null"));
    }
    CStr::from_ptr(value)
        .to_str()
        .map_err(|_| format!("{name} is not valid UTF-8"))
}

fn write_error_buffer(buffer: *mut c_char, length: usize, message: &str) {
    if buffer.is_null() || length == 0 {
        return;
    }
    let bytes = message.as_bytes();
    let copy = bytes.len().min(length - 1);
    unsafe {
        ptr::copy_nonoverlapping(bytes.as_ptr(), buffer as *mut u8, copy);
        *(buffer as *mut u8).add(copy) = 0;
    }
}

/// Verifies the downloaded gzip archive against `expected_sha256` and decompresses
/// it atomically to `output_path`. Returns 0 on success, -1 on failure.
#[no_mangle]
pub unsafe extern "C" fn futter_prepare_asset(
    archive_path: *const c_char,
    output_path: *const c_char,
    expected_sha256: *const c_char,
) -> i32 {
    clear_last_error();
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let archive = c_path(archive_path, "archive_path")?;
        let output = c_path(output_path, "output_path")?;
        let sha = c_path(expected_sha256, "expected_sha256")?;
        prepare_asset(Path::new(archive), Path::new(output), sha).map(|_| ())
    }));

    match result {
        Ok(Ok(())) => 0,
        Ok(Err(message)) => {
            set_last_error(message);
            -1
        }
        Err(_) => {
            set_last_error("internal panic while preparing model asset");
            -1
        }
    }
}

pub struct EngineHandle {
    inner: Mutex<AsrEngine>,
}

fn lock_engine<'a>(handle: *mut EngineHandle) -> Option<std::sync::MutexGuard<'a, AsrEngine>> {
    if handle.is_null() {
        set_last_error("engine handle is null");
        return None;
    }
    let handle = unsafe { &*handle };
    Some(match handle.inner.lock() {
        Ok(guard) => guard,
        Err(poisoned) => poisoned.into_inner(),
    })
}

type EventCallback = Option<extern "C" fn(user: *mut c_void, event_json: *const c_char)>;

fn emit_events(events: &[tinyasr::Event], callback: EventCallback, user: *mut c_void) -> i32 {
    let Some(callback) = callback else {
        return events.len() as i32;
    };
    for json in events_json(events) {
        let Ok(cjson) = CString::new(json) else {
            continue;
        };
        callback(user, cjson.as_ptr());
    }
    events.len() as i32
}

/// Loads the recognizer, VAD and optional paragraph model and creates a session.
/// `para_path` may be null. Returns null on failure and writes a message to
/// `error_buffer` when provided.
#[no_mangle]
pub unsafe extern "C" fn futter_asr_create(
    model_path: *const c_char,
    vad_path: *const c_char,
    para_path: *const c_char,
    language: *const c_char,
    threads: u32,
    error_buffer: *mut c_char,
    error_length: usize,
) -> *mut EngineHandle {
    clear_last_error();
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let model = c_path(model_path, "model_path")?;
        let vad = c_path(vad_path, "vad_path")?;
        let language = c_path(language, "language")?;
        let para = if para_path.is_null() {
            None
        } else {
            Some(Path::new(c_path(para_path, "para_path")?))
        };
        AsrEngine::create(
            Path::new(model),
            Path::new(vad),
            para,
            language,
            threads.max(1) as usize,
        )
    }));

    match result {
        Ok(Ok(engine)) => Box::into_raw(Box::new(EngineHandle {
            inner: Mutex::new(engine),
        })),
        Ok(Err(message)) => {
            write_error_buffer(error_buffer, error_length, &message);
            set_last_error(message);
            ptr::null_mut()
        }
        Err(_) => {
            let message = "internal panic while loading the speech model";
            write_error_buffer(error_buffer, error_length, message);
            set_last_error(message);
            ptr::null_mut()
        }
    }
}

/// Starts a new utterance on an existing engine. Returns 0 on success.
#[no_mangle]
pub unsafe extern "C" fn futter_asr_start(handle: *mut EngineHandle) -> i32 {
    clear_last_error();
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let mut engine = lock_engine(handle).ok_or_else(|| "engine handle is null".to_string())?;
        engine.start()
    }));
    match result {
        Ok(Ok(())) => 0,
        Ok(Err(message)) => {
            set_last_error(message);
            -1
        }
        Err(_) => {
            set_last_error("internal panic while starting recognition");
            -1
        }
    }
}

/// Feeds mono 16 kHz float samples. Events are delivered synchronously through
/// the callback as UTF-8 JSON, one object per event.
#[no_mangle]
pub unsafe extern "C" fn futter_asr_push(
    handle: *mut EngineHandle,
    samples: *const f32,
    sample_count: usize,
    callback: EventCallback,
    user: *mut c_void,
) -> i32 {
    clear_last_error();
    if samples.is_null() && sample_count > 0 {
        set_last_error("samples pointer is null");
        return -1;
    }
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let mut engine = lock_engine(handle).ok_or_else(|| "engine handle is null".to_string())?;
        let slice = if sample_count == 0 {
            &[][..]
        } else {
            std::slice::from_raw_parts(samples, sample_count)
        };
        let events = engine.push(slice)?;
        Ok::<i32, String>(emit_events(&events, callback, user))
    }));
    match result {
        Ok(Ok(count)) => count,
        Ok(Err(message)) => {
            set_last_error(message);
            -1
        }
        Err(_) => {
            set_last_error("internal panic while processing audio");
            -1
        }
    }
}

/// Finalises the current utterance and emits remaining events. Returns the event
/// count (0 or more), or -1 on failure.
#[no_mangle]
pub unsafe extern "C" fn futter_asr_finish(
    handle: *mut EngineHandle,
    callback: EventCallback,
    user: *mut c_void,
) -> i32 {
    clear_last_error();
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let mut engine = lock_engine(handle).ok_or_else(|| "engine handle is null".to_string())?;
        let events = engine.finish()?;
        Ok::<i32, String>(emit_events(&events, callback, user))
    }));
    match result {
        Ok(Ok(count)) => count,
        Ok(Err(message)) => {
            set_last_error(message);
            -1
        }
        Err(_) => {
            set_last_error("internal panic while finishing recognition");
            -1
        }
    }
}

/// Releases the engine and its loaded model.
#[no_mangle]
pub unsafe extern "C" fn futter_asr_destroy(handle: *mut EngineHandle) {
    if !handle.is_null() {
        drop(Box::from_raw(handle));
    }
}

/// Returns the comma-separated language codes belonging to the loaded model.
/// The pointer is owned by the engine and must be copied before destroying it.
#[no_mangle]
pub unsafe extern "C" fn futter_asr_model_languages(handle: *mut EngineHandle) -> *const c_char {
    if handle.is_null() {
        set_last_error("engine handle is null");
        return ptr::null();
    }
    let engine = &(*handle).inner;
    let guard = match engine.lock() {
        Ok(guard) => guard,
        Err(poisoned) => poisoned.into_inner(),
    };
    let joined = guard.model_languages().join(",");
    match CString::new(joined) {
        Ok(value) => value.into_raw(),
        Err(_) => {
            set_last_error("cannot encode model language list");
            ptr::null()
        }
    }
}

/// Frees a string returned by `futter_asr_model_languages`.
#[no_mangle]
pub unsafe extern "C" fn futter_string_free(value: *mut c_char) {
    if !value.is_null() {
        drop(CString::from_raw(value));
    }
}
