// Floating capsule: live transcript preview + waveform bars driven by real microphone RMS.
const { listen } = window.__TAURI__.event;

const root = document.getElementById("root");
const previewEl = document.getElementById("preview");
const previewGlass = document.getElementById("previewGlass");
const barsEl = document.getElementById("bars");
const noticeTitle = document.getElementById("noticeTitle");
const noticeDetail = document.getElementById("noticeDetail");

const isMac = (navigator.userAgent || "").includes("Mac");
document.documentElement.dataset.os = isMac ? "mac" : "windows";

// Rest heights mirror the attached reference: taller in the middle, one small dot on the right side.
const BAR_BASE = [0.72, 0.66, 0.56, 0.72, 0.94, 1.0, 0.72, 0.26, 0.62, 0.80];
const HISTORY_LEN = 14;
const levels = new Array(HISTORY_LEN).fill(0);
const bars = [];
for (let i = 0; i < BAR_BASE.length; i++) {
  const bar = document.createElement("span");
  bar.className = "bar";
  barsEl.appendChild(bar);
  bars.push(bar);
}

let mode = "hidden";
let target = 0;
let smooth = 0;
let phase = 0;
let lastFrame = performance.now();

function setPreview(text) {
  previewEl.textContent = text || "";
  previewEl.dir = "auto";
  previewGlass.classList.toggle("is-empty", !text);
  // Keep the newest line visible when more than 3 lines arrived.
  previewEl.scrollTop = previewEl.scrollHeight;
}

function setMode(next) {
  mode = next;
  root.dataset.mode = next;
  if (next !== "listening") target = 0;
}

listen("float-state", (event) => {
  const payload = event.payload || {};
  if (payload.mode === "notice") {
    noticeTitle.textContent = payload.text || "";
    noticeDetail.textContent = payload.detail || "";
    noticeDetail.classList.toggle("hidden", !payload.detail);
    setMode("notice");
  } else if (payload.mode === "listening") {
    if (mode !== "listening") setPreview("");
    setMode("listening");
  } else if (payload.mode === "finalizing") {
    setMode("finalizing");
  } else {
    setMode("hidden");
  }
});

listen("preview", (event) => {
  const payload = event.payload || {};
  setPreview(payload.text || "");
});

listen("audio_level", (event) => {
  const value = Number(event.payload && event.payload.level);
  target = Number.isFinite(value) ? Math.max(0, Math.min(1, value)) : 0;
  if (mode !== "listening") target = 0;
});

function frame(now) {
  const dt = Math.min(0.05, Math.max(0.004, (now - lastFrame) / 1000));
  lastFrame = now;

  const response = mode === "listening" ? 15 : 7;
  smooth += (target - smooth) * Math.min(1, dt * response);
  levels.shift();
  levels.push(smooth);

  phase += dt * (1.4 + smooth * 3.4);

  for (let i = 0; i < bars.length; i++) {
    const offset = Math.round(i * 0.85);
    const recent = levels[Math.max(0, HISTORY_LEN - 1 - offset)];
    const older = levels[Math.max(0, HISTORY_LEN - 2 - offset)];
    const energy = Math.max(0, Math.min(1, recent * 0.72 + older * 0.28));
    const base = BAR_BASE[i];
    // Subtle phase-shifted breathing so the row feels alive while the level follows real RMS.
    // At rest the bars keep the proportions of the reference image; louder speech stretches them outward.
    const breathe = 1 + Math.sin(phase + i * 0.78) * (0.025 + 0.07 * energy);
    const scale = Math.max(0.08, Math.min(1.15, base * (0.70 + 0.48 * energy) * breathe));
    bars[i].style.transform = `scaleY(${scale.toFixed(3)})`;
  }

  requestAnimationFrame(frame);
}

requestAnimationFrame(frame);
document.addEventListener("contextmenu", (event) => event.preventDefault());
