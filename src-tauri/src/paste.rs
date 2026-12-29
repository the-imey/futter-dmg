//! Clipboard handling and synthetic Paste (Cmd+V / Ctrl+V), restoring the previous clipboard afterwards.
//! If paste is impossible the transcribed text is left on the clipboard.

use arboard::{Clipboard, ImageData};
use enigo::Direction::{Click, Press, Release};
use enigo::{Enigo, Key, Keyboard, Settings};
use std::sync::Mutex;
use std::time::Duration;

static CLIPBOARD_LOCK: Mutex<()> = Mutex::new(());

enum Backup {
    Text(String),
    Image(ImageData<'static>),
    None,
}

pub fn copy_text(text: &str) -> Result<(), String> {
    let _guard = CLIPBOARD_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let mut clipboard = Clipboard::new().map_err(|e| format!("دسترسی به کلیپ‌بورد ممکن نشد: {e}"))?;
    clipboard
        .set_text(text.to_string())
        .map_err(|e| format!("نوشتن در کلیپ‌بورد ممکن نشد: {e}"))
}

/// Puts `text` on the clipboard and presses Paste in the focused field.
/// On `Err`, the clipboard is deliberately left holding `text`.
pub fn deliver(text: &str) -> Result<(), String> {
    let _guard = CLIPBOARD_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let mut clipboard = Clipboard::new().map_err(|e| format!("کلیپ‌بورد: {e}"))?;

    let backup = match clipboard.get_text() {
        Ok(previous) => Backup::Text(previous),
        Err(_) => match clipboard.get_image() {
            Ok(image) => Backup::Image(image),
            Err(_) => Backup::None,
        },
    };

    clipboard
        .set_text(text.to_string())
        .map_err(|e| format!("نوشتن در کلیپ‌بورد ممکن نشد: {e}"))?;

    #[cfg(target_os = "macos")]
    if !accessibility_granted() {
        return Err("دسترسی دسترس‌پذیری داده نشده است".to_string());
    }

    let mut enigo = match Enigo::new(&Settings::default()) {
        Ok(enigo) => enigo,
        Err(e) => return Err(format!("شبیه‌سازی صفحه‌کلید ممکن نشد: {e}")),
    };
    let modifier = if cfg!(target_os = "macos") {
        Key::Meta
    } else {
        Key::Control
    };

    let sent = (|| -> Result<(), String> {
        enigo.key(modifier, Press).map_err(|e| e.to_string())?;
        let result = enigo.key(Key::Unicode('v'), Click).map_err(|e| e.to_string());
        let released = enigo.key(modifier, Release).map_err(|e| e.to_string());
        result.and(released)
    })();

    if let Err(e) = sent {
        let _ = enigo.key(modifier, Release);
        return Err(format!("ارسال Paste ممکن نشد: {e}"));
    }

    // Give the target app time to read the clipboard before restoring the previous content.
    std::thread::sleep(Duration::from_millis(200));
    let _ = match backup {
        Backup::Text(previous) => clipboard.set_text(previous),
        Backup::Image(image) => clipboard.set_image(image),
        Backup::None => clipboard.set_text(String::new()),
    };
    Ok(())
}

#[cfg(target_os = "macos")]
pub fn accessibility_granted() -> bool {
    unsafe extern "C" {
        fn AXIsProcessTrusted() -> bool;
    }
    unsafe { AXIsProcessTrusted() }
}

#[cfg(not(target_os = "macos"))]
pub fn accessibility_granted() -> bool {
    true
}

#[cfg(target_os = "macos")]
pub fn open_accessibility_settings() -> Result<(), String> {
    request_accessibility();
    std::process::Command::new("open")
        .arg("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        .status()
        .map_err(|e| format!("باز کردن تنظیمات سیستم ممکن نشد: {e}"))?;
    Ok(())
}

/// Asks macOS to add FUtter to the Accessibility list (the system prompt with an "Open System Settings" button).
/// The prompt flag only adds the app to the list; the user still has to switch it on.
#[cfg(target_os = "macos")]
fn request_accessibility() {
    use std::ffi::c_void;
    type CFTypeRef = *const c_void;

    #[link(name = "ApplicationServices", kind = "framework")]
    unsafe extern "C" {
        fn AXIsProcessTrustedWithOptions(options: CFTypeRef) -> bool;
        static kAXTrustedCheckOptionPrompt: CFTypeRef;
    }
    #[link(name = "CoreFoundation", kind = "framework")]
    unsafe extern "C" {
        static kCFBooleanTrue: CFTypeRef;
        static kCFTypeDictionaryKeyCallBacks: c_void;
        static kCFTypeDictionaryValueCallBacks: c_void;
        fn CFDictionaryCreate(
            allocator: CFTypeRef,
            keys: *const *const c_void,
            values: *const *const c_void,
            num_values: isize,
            key_callbacks: *const c_void,
            value_callbacks: *const c_void,
        ) -> CFTypeRef;
        fn CFRelease(value: CFTypeRef);
    }

    if accessibility_granted() {
        return;
    }
    unsafe {
        let keys = [kAXTrustedCheckOptionPrompt];
        let values = [kCFBooleanTrue];
        let dict = CFDictionaryCreate(
            std::ptr::null(),
            keys.as_ptr(),
            values.as_ptr(),
            1,
            &kCFTypeDictionaryKeyCallBacks as *const c_void,
            &kCFTypeDictionaryValueCallBacks as *const c_void,
        );
        if !dict.is_null() {
            let _ = AXIsProcessTrustedWithOptions(dict);
            CFRelease(dict);
        }
    }
}

#[cfg(not(target_os = "macos"))]
pub fn open_accessibility_settings() -> Result<(), String> {
    Ok(())
}
