// FUtter main window: history, settings, onboarding and shortcut recorder.
const { invoke } = window.__TAURI__.core;
const { listen } = window.__TAURI__.event;

const $ = (id) => document.getElementById(id);

const state = {
  platform: "windows",
  settings: null,
  defaultShortcut: "control+alt+space",
  history: [],
  devices: [],
  engineReady: false,
  engineError: null,
  shortcutError: null,
  accessibility: true,
  capturing: null,
  micOk: false,
  micFailed: false,
  micError: "",
  micName: "",
  activeView: "history",
  toastTimer: null,
  axTimer: null,
};

const MAC_MODIFIERS = { control: "⌃", alt: "⌥", shift: "⇧", meta: "⌘" };
const WIN_MODIFIERS = { control: "Ctrl", alt: "Alt", shift: "Shift", meta: "Win" };
const KEY_LABELS = {
  space: "Space",
  enter: "Enter",
  tab: "Tab",
  escape: "Esc",
  backspace: "⌫",
  delete: "Del",
  up: "↑",
  down: "↓",
  left: "←",
  right: "→",
  home: "Home",
  end: "End",
  pageup: "PgUp",
  pagedown: "PgDn",
  insert: "Ins",
  backquote: "`",
  minus: "-",
  equal: "=",
  bracketleft: "[",
  bracketright: "]",
  backslash: "\\",
  semicolon: ";",
  quote: "'",
  comma: ",",
  period: ".",
  slash: "/",
};

const MODIFIER_CODES = new Set([
  "ControlLeft", "ControlRight", "AltLeft", "AltRight",
  "ShiftLeft", "ShiftRight", "MetaLeft", "MetaRight",
]);

function toPersianDigits(value) {
  const map = "۰۱۲۳۴۵۶۷۸۹";
  return String(value).replace(/[0-9]/g, (d) => map[Number(d)]);
}

function errorText(err) {
  if (!err) return "خطای ناشناخته";
  if (typeof err === "string") return err;
  return err.message || String(err);
}

function setMessage(el, text, kind) {
  el.textContent = text || "";
  el.classList.toggle("is-error", kind === "error");
  el.classList.toggle("is-ok", kind === "ok");
}

function showToast(text, kind) {
  if (!text) return;
  const el = $("toast");
  el.textContent = text;
  el.dataset.kind = kind || "";
  el.classList.add("is-visible");
  clearTimeout(state.toastTimer);
  state.toastTimer = setTimeout(() => el.classList.remove("is-visible"), 2800);
}

// ------------------------------------------------------------ shortcuts

function tokens(canonical) {
  return String(canonical || "").split("+").map((t) => t.trim()).filter(Boolean);
}

function tokenLabel(token) {
  const t = token.toLowerCase();
  const mods = state.platform === "macos" ? MAC_MODIFIERS : WIN_MODIFIERS;
  if (t === "commandorcontrol" || t === "cmdorctrl" || t === "cmdorcontrol" || t === "commandorctrl") {
    return state.platform === "macos" ? "⌘" : "Ctrl";
  }
  if (t === "control" || t === "ctrl") return mods.control;
  if (t === "alt" || t === "option") return mods.alt;
  if (t === "shift") return mods.shift;
  if (t === "meta" || t === "super" || t === "command" || t === "cmd") return mods.meta;
  if (KEY_LABELS[t]) return KEY_LABELS[t];
  if (/^key[a-z]$/.test(t)) return t.slice(3).toUpperCase();
  if (/^digit[0-9]$/.test(t)) return t.slice(5);
  if (/^f([1-9]|1[0-9]|2[0-4])$/.test(t)) return t.toUpperCase();
  if (t.startsWith("numpad")) return "Num" + t.slice(6).toUpperCase();
  if (t.length <= 4) return token.toUpperCase();
  return token.charAt(0).toUpperCase() + token.slice(1);
}

function keysFragment(canonical) {
  const frag = document.createDocumentFragment();
  tokens(canonical).forEach((token, index) => {
    if (index > 0) {
      const sep = document.createElement("span");
      sep.className = "sep";
      sep.textContent = "+";
      frag.appendChild(sep);
    }
    const key = document.createElement("kbd");
    key.textContent = tokenLabel(token);
    frag.appendChild(key);
  });
  return frag;
}

function renderKeys(el, canonical) {
  el.replaceChildren();
  el.appendChild(keysFragment(canonical));
}

function placeholder(text) {
  const span = document.createElement("span");
  span.className = "shortcut-placeholder";
  span.textContent = text;
  return span;
}

function renderShortcutDisplays() {
  const shortcut = state.settings.shortcut;
  renderKeys($("historyKeys"), shortcut);
  renderKeys($("emptyKeys"), shortcut);

  const settingsBox = $("settingsShortcut");
  const onboardBox = $("onboardShortcut");
  settingsBox.classList.toggle("is-capturing", state.capturing === "settings");
  onboardBox.classList.toggle("is-capturing", state.capturing === "onboard");

  if (state.capturing === "settings") {
    $("settingsShortcutValue").replaceChildren(placeholder("کلیدهای دلخواه را فشار دهید…"));
  } else {
    renderKeys($("settingsShortcutValue"), shortcut);
  }
  if (state.capturing === "onboard") {
    $("onboardShortcutValue").replaceChildren(placeholder("کلیدهای دلخواه را فشار دهید…"));
  } else {
    renderKeys($("onboardShortcutValue"), shortcut);
  }
}

function codeToKey(code) {
  if (/^Key[A-Z]$/.test(code)) return code.slice(3);
  if (/^Digit[0-9]$/.test(code)) return code.slice(5);
  if (/^F([1-9]|1[0-9]|2[0-4])$/.test(code)) return code;
  const map = {
    Space: "Space", Enter: "Enter", Tab: "Tab", Backspace: "Backspace", Delete: "Delete",
    ArrowUp: "Up", ArrowDown: "Down", ArrowLeft: "Left", ArrowRight: "Right",
    Backquote: "Backquote", Minus: "Minus", Equal: "Equal", BracketLeft: "BracketLeft",
    BracketRight: "BracketRight", Backslash: "Backslash", Semicolon: "Semicolon",
    Quote: "Quote", Comma: "Comma", Period: "Period", Slash: "Slash",
    Home: "Home", End: "End", PageUp: "PageUp", PageDown: "PageDown", Insert: "Insert",
  };
  return map[code] || null;
}

function shortcutFromEvent(event) {
  const key = codeToKey(event.code);
  if (!key) return { error: "این کلید پشتیبانی نمی‌شود؛ یک حرف، عدد، Space یا کلید F استفاده کنید." };
  if (!event.ctrlKey && !event.altKey && !event.metaKey) {
    return { error: "حداقل یکی از کلیدهای Control، Option/Alt یا Command/Windows را همراه کلید اصلی نگه دارید." };
  }
  const mods = [];
  if (event.shiftKey) mods.push("shift");
  if (event.ctrlKey) mods.push("control");
  if (event.altKey) mods.push("alt");
  if (event.metaKey) mods.push("meta");
  return { shortcut: [...mods, key].join("+") };
}

async function startCapture(target) {
  if (state.capturing) return;
  state.capturing = target;
  const msgEl = target === "onboard" ? $("onboardShortcutMsg") : $("settingsShortcutMsg");
  setMessage(msgEl, "", "");
  try {
    await invoke("pause_shortcut");
  } catch (err) {
    console.warn("pause_shortcut:", err);
  }
  renderShortcutDisplays();
}

async function cancelCapture() {
  if (!state.capturing) return;
  state.capturing = null;
  try {
    await invoke("resume_shortcut");
  } catch (err) {
    console.warn("resume_shortcut:", err);
  }
  renderShortcutDisplays();
}

async function applyShortcut(shortcut, target, msgEl) {
  state.capturing = null;
  renderShortcutDisplays();
  setMessage(msgEl, "در حال بررسی شورتکات…", "");
  try {
    const canonical = await invoke("set_shortcut", { shortcut });
    state.settings.shortcut = canonical;
    state.shortcutError = null;
    setMessage($("onboardShortcutMsg"), "", "");
    setMessage($("settingsShortcutMsg"), "", "");
    setMessage(msgEl, "شورتکات ذخیره شد.", "ok");
    renderShortcutDisplays();
  } catch (err) {
    setMessage(msgEl, errorText(err), "error");
    renderShortcutDisplays();
    showToast("این شورتکات ثبت نشد؛ شورتکات قبلی فعال ماند.", "warn");
  }
}

function onCaptureKeyDown(event) {
  if (!state.capturing) return;
  if (MODIFIER_CODES.has(event.code)) {
    event.preventDefault();
    return;
  }
  if (event.code === "Escape" && !event.ctrlKey && !event.altKey && !event.metaKey && !event.shiftKey) {
    event.preventDefault();
    event.stopPropagation();
    cancelCapture();
    return;
  }
  event.preventDefault();
  event.stopPropagation();

  const target = state.capturing;
  const msgEl = target === "onboard" ? $("onboardShortcutMsg") : $("settingsShortcutMsg");
  const result = shortcutFromEvent(event);
  if (result.error) {
    setMessage(msgEl, result.error, "error");
    return;
  }
  applyShortcut(result.shortcut, target, msgEl);
}

function onCaptureKeyUp(event) {
  if (state.capturing && MODIFIER_CODES.has(event.code)) event.preventDefault();
}

// ------------------------------------------------------------ onboarding / permissions

function updateOnboardUI() {
  const isMac = state.platform === "macos";
  $("permAxRow").classList.toggle("hidden", !isMac);

  const micRow = $("permMicRow");
  micRow.classList.toggle("is-ok", state.micOk);
  micRow.classList.toggle("is-error", !state.micOk && state.micFailed);
  $("btnProbeMic").textContent = state.micOk ? "فعال است" : "فعال‌سازی";
  if (state.micOk) {
    $("permMicDesc").textContent = `میکروفون آماده است${state.micName ? ` (${state.micName})` : ""}.`;
  } else if (state.micFailed) {
    $("permMicDesc").textContent = state.micError;
  } else {
    $("permMicDesc").textContent = "برای ضبط صدای شما؛ پردازش روی همین دستگاه انجام می‌شود.";
  }

  const axRow = $("permAxRow");
  axRow.classList.toggle("is-ok", !!state.accessibility);
  $("btnOpenAx").textContent = state.accessibility ? "فعال است" : "باز کردن تنظیمات";

  $("btnOnboardStart").disabled = !state.micOk;
  const foot = $("onboardFoot");
  foot.classList.remove("is-warn");
  if (!state.micOk) {
    foot.textContent = "برای ادامه، دسترسی میکروفون را فعال کنید.";
  } else if (isMac && !state.accessibility) {
    foot.textContent = "میکروفون آماده است. بدون دسترسی دسترس‌پذیری، پیست خودکار ممکن نیست و متن در کلیپ‌بورد می‌ماند.";
    foot.classList.add("is-warn");
  } else {
    foot.textContent = "همه‌چیز آماده است. با نگه داشتن شورتکات شروع کنید.";
  }
}

async function probeMicrophone() {
  const button = $("btnProbeMic");
  button.disabled = true;
  state.micFailed = false;
  $("permMicDesc").textContent = "در حال درخواست دسترسی و بررسی میکروفون…";
  try {
    const name = await invoke("probe_microphone", { device: state.settings.microphone || null });
    state.micOk = true;
    state.micFailed = false;
    state.micName = name || "";
    state.micError = "";
  } catch (err) {
    state.micOk = false;
    state.micFailed = true;
    state.micError = errorText(err);
    showToast("دسترسی میکروفون فعال نشد؛ در تنظیمات سیستم اجازه دهید.", "error");
  } finally {
    button.disabled = false;
    updateOnboardUI();
  }
}

function startAccessibilityPolling() {
  if (state.axTimer) clearInterval(state.axTimer);
  if (state.platform !== "macos") return;
  const tick = async () => {
    try {
      const granted = await invoke("check_accessibility");
      if (granted !== state.accessibility) {
        state.accessibility = granted;
        updateOnboardUI();
        if (granted) showToast("دسترسی دسترس‌پذیری فعال شد.", "ok");
      }
    } catch (_) { /* ignore */ }
  };
  tick();
  state.axTimer = setInterval(tick, 1500);
}

// ------------------------------------------------------------ history

function formatTime(ms) {
  if (!ms) return "";
  try {
    return new Intl.DateTimeFormat("fa-IR", {
      year: "numeric",
      month: "long",
      day: "numeric",
      hour: "2-digit",
      minute: "2-digit",
    }).format(new Date(ms));
  } catch (_) {
    return new Date(ms).toLocaleString("fa-IR");
  }
}

function trashIcon() {
  const holder = document.createElement("span");
  holder.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 7h14M10 7V4.8h4V7M7 7l.8 11.2h8.4L17 7M10 10.5v4.5M14 10.5v4.5" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"/></svg>';
  return holder.firstElementChild;
}

function renderHistory() {
  const list = $("historyList");
  list.replaceChildren();
  const empty = state.history.length === 0;
  $("historyEmpty").classList.toggle("hidden", !empty);
  $("shortcutStrip").classList.toggle("hidden", empty);
  $("btnClearHistory").disabled = empty;

  for (const item of state.history) {
    const card = document.createElement("div");
    card.className = "history-card";
    card.tabIndex = 0;
    card.setAttribute("role", "button");
    card.setAttribute("aria-label", "کپی متن");
    card.dataset.id = item.id;

    const text = document.createElement("p");
    text.className = "history-text";
    text.dir = "auto";
    text.textContent = item.text;

    const meta = document.createElement("div");
    meta.className = "history-meta";

    const chip = document.createElement("span");
    chip.className = "lang-chip";
    chip.textContent = item.lang === "en" ? "EN" : "FA";

    const time = document.createElement("span");
    time.className = "history-time";
    time.textContent = formatTime(item.createdAt);

    const hint = document.createElement("span");
    hint.className = "copy-hint";
    hint.textContent = "برای کپی کلیک کنید";

    const remove = document.createElement("button");
    remove.className = "icon-btn";
    remove.type = "button";
    remove.title = "حذف";
    remove.setAttribute("aria-label", "حذف این متن");
    remove.appendChild(trashIcon());
    remove.addEventListener("click", async (event) => {
      event.stopPropagation();
      try {
        const updated = await invoke("delete_history", { id: item.id });
        state.history = updated || [];
        renderHistory();
      } catch (err) {
        showToast(errorText(err), "error");
      }
    });

    meta.append(chip, time, hint, remove);
    card.append(text, meta);
    card.addEventListener("click", () => copyTranscript(item.text));
    card.addEventListener("keydown", (event) => {
      if (event.key === "Enter" || event.key === " ") {
        event.preventDefault();
        copyTranscript(item.text);
      }
    });
    list.appendChild(card);
  }
}

async function copyTranscript(text) {
  try {
    await invoke("copy_text", { text });
    showToast("کپی شد", "ok");
  } catch (err) {
    showToast(errorText(err), "error");
  }
}

// ------------------------------------------------------------ engine / settings

function renderEngine() {
  const pill = $("enginePill");
  pill.classList.remove("is-loading", "is-ready", "is-error");
  const banner = $("engineBanner");
  if (state.engineReady) {
    pill.classList.add("is-ready");
    $("enginePillText").textContent = "آماده";
    banner.classList.add("hidden");
  } else if (state.engineError) {
    pill.classList.add("is-error");
    $("enginePillText").textContent = "خطای مدل";
    $("engineBannerText").textContent = state.engineError;
    banner.classList.remove("hidden");
  } else {
    pill.classList.add("is-loading");
    $("enginePillText").textContent = "آماده‌سازی مدل…";
    banner.classList.add("hidden");
  }
}

async function retryEngine() {
  state.engineReady = false;
  state.engineError = null;
  renderEngine();
  try {
    await invoke("retry_engine");
  } catch (err) {
    state.engineError = errorText(err);
    renderEngine();
  }
}

function renderDevices() {
  const select = $("micSelect");
  select.replaceChildren();

  const def = document.createElement("option");
  def.value = "";
  def.textContent = "میکروفون پیش‌فرض سیستم";
  select.appendChild(def);

  for (const name of state.devices) {
    const option = document.createElement("option");
    option.value = name;
    option.textContent = name;
    select.appendChild(option);
  }

  const saved = state.settings.microphone || "";
  if (saved && !state.devices.includes(saved)) {
    const option = document.createElement("option");
    option.value = saved;
    option.textContent = `${saved} (در دسترس نیست)`;
    select.appendChild(option);
  }
  select.value = saved;
}

function renderSettingsControls() {
  $("autostartToggle").checked = !!state.settings.autostart;
}

function setView(view) {
  state.activeView = view;
  document.querySelectorAll(".nav-btn").forEach((button) => {
    button.classList.toggle("is-active", button.dataset.nav === view);
  });
  document.querySelectorAll(".view").forEach((section) => {
    section.classList.toggle("is-active", section.id === `view-${view}`);
  });
}

function renderAll() {
  renderEngine();
  renderHistory();
  renderDevices();
  renderSettingsControls();
  renderShortcutDisplays();
  updateOnboardUI();
}

// ------------------------------------------------------------ wiring

function bindEvents() {
  document.querySelectorAll(".nav-btn").forEach((button) => {
    button.addEventListener("click", () => setView(button.dataset.nav));
  });

  $("btnMinimize").addEventListener("click", () => invoke("minimize_main").catch(() => {}));
  $("btnClose").addEventListener("click", () => invoke("hide_main").catch(() => {}));

  $("enginePill").addEventListener("click", () => {
    if (!state.engineReady && state.engineError) retryEngine();
  });
  $("btnRetryEngine").addEventListener("click", retryEngine);

  $("settingsShortcut").addEventListener("click", () => {
    if (state.capturing === "settings") cancelCapture();
    else startCapture("settings");
  });
  $("onboardShortcut").addEventListener("click", () => {
    if (state.capturing === "onboard") cancelCapture();
    else startCapture("onboard");
  });
  $("btnResetShortcut").addEventListener("click", () => {
    if (state.capturing) return;
    applyShortcut(state.defaultShortcut, "settings", $("settingsShortcutMsg"));
  });

  window.addEventListener("keydown", onCaptureKeyDown, true);
  window.addEventListener("keyup", onCaptureKeyUp, true);

  $("btnClearHistory").addEventListener("click", () => {
    if (!state.history.length) return;
    $("confirmModal").classList.remove("hidden");
  });
  $("confirmCancel").addEventListener("click", () => $("confirmModal").classList.add("hidden"));
  $("confirmModal").addEventListener("click", (event) => {
    if (event.target === $("confirmModal")) $("confirmModal").classList.add("hidden");
  });
  $("confirmDelete").addEventListener("click", async () => {
    try {
      const updated = await invoke("clear_history");
      state.history = updated || [];
      renderHistory();
      showToast("تاریخچه پاک شد.", "ok");
    } catch (err) {
      showToast(errorText(err), "error");
    } finally {
      $("confirmModal").classList.add("hidden");
    }
  });

  $("autostartToggle").addEventListener("change", async (event) => {
    const wanted = event.target.checked;
    try {
      await invoke("set_autostart", { enabled: wanted });
      state.settings.autostart = wanted;
      showToast(wanted ? "اجرا هنگام ورود فعال شد." : "اجرا هنگام ورود غیرفعال شد.", "ok");
    } catch (err) {
      event.target.checked = !wanted;
      showToast(errorText(err), "error");
    }
  });

  $("micSelect").addEventListener("change", async (event) => {
    const device = event.target.value || null;
    try {
      const saved = await invoke("set_microphone", { device });
      state.settings.microphone = saved;
      setMessage($("micMsg"), "میکروفون ذخیره شد.", "ok");
    } catch (err) {
      setMessage($("micMsg"), errorText(err), "error");
      renderDevices();
    }
  });

  $("btnRefreshMics").addEventListener("click", async () => {
    try {
      const fresh = await invoke("bootstrap");
      state.devices = fresh.devices || [];
      renderDevices();
      setMessage($("micMsg"), "فهرست میکروفون‌ها بروز شد.", "ok");
    } catch (err) {
      setMessage($("micMsg"), errorText(err), "error");
    }
  });

  $("btnProbeMic").addEventListener("click", probeMicrophone);
  $("btnOpenAx").addEventListener("click", async () => {
    try {
      await invoke("open_accessibility_settings");
    } catch (err) {
      showToast(errorText(err), "error");
    }
  });

  $("btnOnboardStart").addEventListener("click", async () => {
    if (!state.micOk) return;
    try {
      await invoke("complete_onboarding");
      state.settings.onboardingComplete = true;
      $("onboarding").classList.add("hidden");
      showToast("FUtter آماده است. برای شروع، شورتکات را نگه دارید.", "ok");
    } catch (err) {
      showToast(errorText(err), "error");
    }
  });

  document.addEventListener("contextmenu", (event) => event.preventDefault());
}

async function init() {
  let boot = null;
  try {
    boot = await invoke("bootstrap");
  } catch (err) {
    console.error("bootstrap:", err);
  }

  if (boot) {
    state.platform = boot.platform || state.platform;
    document.documentElement.dataset.os = state.platform === "macos" ? "mac" : "windows";
    state.settings = boot.settings;
    state.history = boot.history || [];
    state.devices = boot.devices || [];
    state.defaultShortcut = boot.defaultShortcut || state.defaultShortcut;
    state.engineReady = !!boot.engineReady;
    state.engineError = boot.engineError || null;
    state.shortcutError = boot.shortcutError || null;
    state.accessibility = !!boot.accessibility;
    $("versionText").textContent = toPersianDigits(boot.version || "0.1.0");
  } else {
    const isMac = (navigator.userAgent || "").includes("Mac");
    state.platform = isMac ? "macos" : "windows";
    document.documentElement.dataset.os = isMac ? "mac" : "windows";
    state.settings = {
      shortcut: "control+alt+space",
      onboardingComplete: false,
      autostart: true,
      microphone: null,
      lastLanguage: "fa",
    };
    state.accessibility = !isMac;
  }

  bindEvents();
  renderAll();

  try {
    await listen("history-updated", (event) => {
      state.history = event.payload || [];
      renderHistory();
    });
    await listen("engine-ready", (event) => {
      const payload = event.payload || {};
      state.engineReady = !!payload.ok;
      state.engineError = payload.ok ? null : (payload.error || "بارگذاری مدل ناموفق بود.");
      renderEngine();
      if (!payload.ok) showToast("بارگذاری مدل ناموفق بود.", "error");
    });
    await listen("toast", (event) => {
      const payload = event.payload || {};
      showToast(payload.text || "", payload.kind || "");
    });
    await listen("refresh", async () => {
      try {
        const fresh = await invoke("bootstrap");
        state.history = fresh.history || [];
        state.devices = fresh.devices || [];
        state.engineReady = !!fresh.engineReady;
        state.engineError = fresh.engineError || null;
        state.accessibility = !!fresh.accessibility;
        renderAll();
      } catch (err) {
        console.warn("refresh:", err);
      }
    });
  } catch (err) {
    console.error("listen:", err);
  }

  startAccessibilityPolling();

  if (state.settings.onboardingComplete) {
    $("onboarding").classList.add("hidden");
  } else {
    $("onboarding").classList.remove("hidden");
  }
  if (document.documentElement.dataset.os === "windows") {
    $("permAxRow").classList.add("hidden");
  }
  updateOnboardUI();

  if (state.shortcutError) {
    setMessage($("settingsShortcutMsg"), state.shortcutError, "error");
    setMessage($("onboardShortcutMsg"), state.shortcutError, "error");
    showToast(state.shortcutError, "warn");
  }
}

init();
