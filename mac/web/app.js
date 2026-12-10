"use strict";

const el = (id) => document.getElementById(id);
const names = {radio: "电台节目", music: "歌曲", npc: "NPC 对话", police: "警用电台"};
let source;
let trackKey = "";
let cues = [];
let anchorPos = 0;
let anchorTime = 0;
let lastPos = -Infinity;
let lastCue;
let timer;
let anchorExpiry;
let disconnectGrace;
let offset = 0;
let wakeLock;
const offsetKey = "gtavi-subtitle-offset-ms";
const prefsKey = "gtavi-subtitle-prefs-v1";
const prefs = {fontSize: "md", langMode: "bilingual", oled: false};

function put(id, value) {
  const node = el(id);
  if (node.textContent !== value) node.textContent = value;
}

function scrollBehavior() {
  return window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth";
}

function resetStageScroll() {
  el("stage").scrollTop = 0;
}

const panelBindings = [
  ["transcript", "toggle-transcript"],
  ["speech-panel", "toggle-speech"],
  ["display-panel", "toggle-display"],
  ["sync", "toggle-sync"]
];

function syncPanelsUI() {
  el("toggle-transcript").hidden = el("transcript").hidden;
  let anyOpen = false;
  for (const [panelId, btnId] of panelBindings) {
    const panel = el(panelId);
    const btn = el(btnId);
    const open = !panel.hidden && panel.open;
    if (open) anyOpen = true;
    btn.setAttribute("aria-expanded", String(open));
    btn.classList.toggle("is-active", open);
  }
  el("viewer").classList.toggle("has-panel-open", anyOpen);
}

function setMode(mode) {
  const transcribing = mode === "transcribing";
  el("viewer").classList.toggle("is-transcribing", transcribing);
  document.body.classList.toggle("is-transcribing", transcribing);
}

function setConnection(text, status) {
  const conn = el("connection");
  if (conn.lastElementChild.textContent !== text) conn.lastElementChild.textContent = text;
  conn.classList.toggle("online", status === "online");
  conn.classList.toggle("transcribing", status === "transcribing");
  conn.classList.toggle("reconnecting", status === "reconnecting");
}

function clearDisconnectGrace() {
  clearTimeout(disconnectGrace);
  disconnectGrace = undefined;
}

function clearTrackState() {
  clearTimeout(timer);
  clearTimeout(anchorExpiry);
  clearDisconnectGrace();
  trackKey = "";
  cues = [];
  lastCue = undefined;
  lastPos = -Infinity;
  el("cue-list").replaceChildren();
  el("transcript").hidden = true;
  el("transcript").open = false;
  syncPanelsUI();
}

function clearCaptions() {
  put("zh", "");
  put("src", "");
  put("speaker", "");
  el("speaker").hidden = true;
}

function idle(title, detail, connection, online) {
  clearTrackState();
  clearCaptions();
  setMode("idle");
  put("library", "");
  put("title", "");
  el("captions").hidden = true;
  el("transcribing-wait").hidden = true;
  el("metadata").hidden = true;
  el("idle").hidden = false;
  put("idle-title", title);
  put("idle-detail", detail);
  resetStageScroll();
  setConnection(connection, online ? "online" : "offline");
}

function hasActiveTrack() {
  return Boolean(trackKey && cues.length);
}

// Keep the same overlapping-cue and gap behavior as SubtitleRepository.
function latestStarted(position) {
  let lo = 0;
  let hi = cues.length;
  while (lo < hi) {
    const mid = (lo + hi) >>> 1;
    if (cues[mid].a <= position) lo = mid + 1;
    else hi = mid;
  }
  return lo - 1;
}

function highlight(index) {
  const list = el("cue-list");
  list.querySelector("[aria-current]")?.removeAttribute("aria-current");
  list.children[index]?.setAttribute("aria-current", "true");
}

function render() {
  clearTimeout(timer);
  if (!trackKey) return;
  const raw = anchorPos + (performance.now() - anchorTime) / 1000 + offset / 1000;
  // A small backward correction holds the displayed position until the audio catches up.
  const pos = raw < lastPos && lastPos - raw < 1.5 ? lastPos : raw;
  lastPos = pos;
  const index = latestStarted(pos);
  const cue = index >= 0 && pos < cues[index].b ? cues[index] : null;
  if (cue !== lastCue) {
    const nextZh = cue?.zh || "";
    const nextSrc = cue?.src || "";
    const nextSpeaker = cue?.speaker || "";
    const textChanged =
      el("zh").textContent !== nextZh ||
      el("src").textContent !== nextSrc ||
      el("speaker").textContent !== nextSpeaker;
    put("zh", nextZh);
    put("src", nextSrc);
    put("speaker", nextSpeaker);
    el("speaker").hidden = !nextSpeaker;
    if (textChanged) resetStageScroll();
    lastCue = cue;
  }
  if (el("transcript").open && el("cue-list").children[index]?.getAttribute("aria-current") !== "true") {
    highlight(index);
  }
  const nextBoundary = Math.min(cue ? cue.b : Infinity, cues[index + 1]?.a ?? Infinity);
  if (Number.isFinite(nextBoundary)) {
    timer = setTimeout(render, Math.max(1, Math.ceil((nextBoundary - raw) * 1000)));
  }
}

function fillTranscript() {
  const list = el("cue-list");
  list.replaceChildren();
  if (!el("transcript").open) return;
  const fragment = document.createDocumentFragment();
  for (const cue of cues) {
    const row = document.createElement("li");
    const time = document.createElement("time");
    const seconds = Math.floor(cue.a);
    time.textContent = Math.floor(seconds / 60) + ":" + String(seconds % 60).padStart(2, "0");
    const zh = document.createElement("span");
    zh.textContent = cue.zh || "";
    const src = document.createElement("small");
    src.lang = "en";
    src.textContent = cue.src || "";
    row.append(time, zh, src);
    fragment.append(row);
  }
  list.append(fragment);
  render();
  const current = list.querySelector("[aria-current]");
  if (current) list.scrollTop += current.getBoundingClientRect().top - list.getBoundingClientRect().top;
}

function update(state) {
  clearDisconnectGrace();
  if (!state || typeof state !== "object") {
    idle("等待识别结果", "未能读取主机的字幕状态。", "等待同步", false);
    return;
  }
  if (state.status === "transcribing") {
    clearTrackState();
    setMode("transcribing");
    const zh = typeof state.zh === "string" && state.zh.trim() ? state.zh : "";
    const src = typeof state.src === "string" && state.src.trim() ? state.src : "";
    const message = typeof state.message === "string" ? state.message.trim() : "";
    const hasText = Boolean(zh || src);
    const textChanged = el("zh").textContent !== zh || el("src").textContent !== src;
    put("library", "通用语音");
    put("title", message);
    put("speaker", "");
    el("speaker").hidden = true;
    put("zh", zh);
    put("src", src);
    el("idle").hidden = true;
    el("metadata").hidden = false;
    el("captions").hidden = !hasText;
    el("transcribing-wait").hidden = hasText;
    if (textChanged || !hasText) resetStageScroll();
    setConnection("识别中", "transcribing");
    return;
  }
  if (state.status !== "locked") {
    if (state.status === "error") idle("主机识别服务异常", state.message || "", "主机异常", false);
    else if (state.status === "ended") idle("收音已结束", state.message || "", "已结束", false);
    else idle("等待游戏声音", state.message || "主机正在监听，识别后将自动显示双语字幕。", "监听中", true);
    return;
  }
  if (!Object.hasOwn(names, state.lib) || !(state.track > 0) || !Number.isFinite(state.pos)) {
    idle("等待识别结果", "主机的字幕状态暂不可用。", "等待同步", false);
    return;
  }
  const key = state.lib + "/" + state.track;
  const fullSnapshot = Array.isArray(state.cues);
  if (key !== trackKey && !fullSnapshot) {
    idle("等待曲目字幕", "", "等待同步", false);
    return;
  }
  if (fullSnapshot) {
    trackKey = key;
    cues = state.cues;
    lastCue = undefined;
    lastPos = -Infinity;
    setMode("locked");
    put("library", names[state.lib]);
    const title = (state.title || "").trim();
    put("title", title === names[state.lib] ? "" : title);
    el("idle").hidden = true;
    el("transcribing-wait").hidden = true;
    el("captions").hidden = false;
    el("metadata").hidden = false;
    el("transcript").hidden = !cues.length;
    if (!cues.length) el("transcript").open = false;
    syncPanelsUI();
  }
  setConnection("已锁定", "online");
  // A silent Wi-Fi drop may precede EventSource.onerror by several seconds.
  // Keep coasting on the current track during brief reconnects instead of flashing blank.
  clearTimeout(anchorExpiry);
  anchorExpiry = setTimeout(() => connect(true), 4000);
  anchorTime = performance.now();
  anchorPos = state.pos;
  if (fullSnapshot && el("transcript").open) fillTranscript();
  else render();
}

function enterReconnecting(detail) {
  if (hasActiveTrack()) {
    setConnection("重连中", "reconnecting");
    if (!disconnectGrace) {
      disconnectGrace = setTimeout(() => {
        disconnectGrace = undefined;
        idle("与主机的连接中断", detail, "重连中", false);
      }, 12000);
    }
    return;
  }
  idle("与主机的连接中断", detail, "重连中", false);
}

function connect(preserveTrack = false) {
  source?.close();
  if (preserveTrack && hasActiveTrack()) {
    setConnection("重连中", "reconnecting");
    if (!disconnectGrace) {
      disconnectGrace = setTimeout(() => {
        disconnectGrace = undefined;
        idle("与主机的连接中断", "请确认主机服务仍在运行，并连接同一局域网。页面会自动重连。", "重连中", false);
      }, 12000);
    }
  } else {
    idle("正在连接主机", "", "连接中", false);
  }
  source = new EventSource("/events");
  const stream = source;
  stream.addEventListener("state", (e) => {
    if (source !== stream) return;
    try {
      update(JSON.parse(e.data));
    } catch {
      idle("等待识别结果", "未能读取主机的字幕状态。", "等待同步", false);
    }
  });
  stream.onerror = () => {
    if (source === stream) {
      enterReconnecting("请确认主机服务仍在运行，并连接同一局域网。页面会自动重连。");
    }
  };
}

function setOffset(value) {
  offset = Number.isFinite(value) ? Math.max(-2000, Math.min(2000, Math.round(value / 50) * 50)) : 0;
  el("offset").value = offset;
  put("offset-value", (offset > 0 ? "+" : "") + offset + " ms");
  lastPos = -Infinity;
  render();
}

let saved = 0;
try { saved = Number(localStorage.getItem(offsetKey)); } catch { /* Private browsing can deny storage. */ }
setOffset(saved);
el("offset").addEventListener("input", () => setOffset(Number(el("offset").value)));
function saveOffset() {
  try { localStorage.setItem(offsetKey, String(offset)); } catch { /* A session-only offset still works. */ }
}
el("offset").addEventListener("change", saveOffset);
el("nudge-back").addEventListener("click", () => { setOffset(offset - 100); saveOffset(); });
el("nudge-forward").addEventListener("click", () => { setOffset(offset + 100); saveOffset(); });
el("reset").addEventListener("click", () => { setOffset(0); saveOffset(); });
el("transcript").addEventListener("toggle", fillTranscript);

function applyPrefs() {
  const viewer = el("viewer");
  viewer.dataset.fontSize = prefs.fontSize;
  viewer.classList.toggle("zh-only", prefs.langMode === "zh-only");
  document.body.classList.toggle("oled", Boolean(prefs.oled));
  const themeMeta = document.querySelector('meta[name="theme-color"]');
  if (themeMeta) themeMeta.setAttribute("content", prefs.oled ? "#000000" : "#101115");
  for (const btn of document.querySelectorAll("[data-font-size]")) {
    const active = btn.dataset.fontSize === prefs.fontSize;
    btn.setAttribute("aria-pressed", String(active));
    btn.classList.toggle("is-selected", active);
  }
  for (const btn of document.querySelectorAll("[data-lang-mode]")) {
    const active = btn.dataset.langMode === prefs.langMode;
    btn.setAttribute("aria-pressed", String(active));
    btn.classList.toggle("is-selected", active);
  }
  const oledBtn = el("toggle-oled");
  if (oledBtn) {
    oledBtn.setAttribute("aria-checked", String(Boolean(prefs.oled)));
    oledBtn.classList.toggle("is-on", Boolean(prefs.oled));
    oledBtn.textContent = prefs.oled ? "开启" : "关闭";
  }
}

function savePrefs() {
  try { localStorage.setItem(prefsKey, JSON.stringify(prefs)); } catch { /* Ignore storage denial. */ }
}

try {
  const rawPrefs = JSON.parse(localStorage.getItem(prefsKey) || "null");
  if (rawPrefs && typeof rawPrefs === "object") {
    if (["sm", "md", "lg", "xl"].includes(rawPrefs.fontSize)) prefs.fontSize = rawPrefs.fontSize;
    if (["bilingual", "zh-only"].includes(rawPrefs.langMode)) prefs.langMode = rawPrefs.langMode;
    if (typeof rawPrefs.oled === "boolean") prefs.oled = rawPrefs.oled;
  }
} catch { /* Ignore corrupted or unavailable storage. */ }
applyPrefs();

for (const btn of document.querySelectorAll("[data-font-size]")) {
  btn.addEventListener("click", () => {
    prefs.fontSize = btn.dataset.fontSize;
    applyPrefs();
    savePrefs();
  });
}
for (const btn of document.querySelectorAll("[data-lang-mode]")) {
  btn.addEventListener("click", () => {
    prefs.langMode = btn.dataset.langMode;
    applyPrefs();
    savePrefs();
  });
}
el("toggle-oled")?.addEventListener("click", () => {
  prefs.oled = !prefs.oled;
  applyPrefs();
  savePrefs();
});

async function requestWakeLock() {
  if (document.hidden || !("wakeLock" in navigator) || wakeLock) return;
  try {
    wakeLock = await navigator.wakeLock.request("screen");
    wakeLock.addEventListener("release", () => { wakeLock = undefined; });
  } catch { /* Battery saver or unsupported Safari contexts can deny wake lock silently. */ }
}

document.addEventListener("pointerdown", () => { if (!wakeLock) requestWakeLock(); }, {passive: true});
document.addEventListener("keydown", () => { if (!wakeLock) requestWakeLock(); }, {passive: true});

function followVisibility() {
  if (document.hidden) {
    source?.close();
    source = undefined;
    idle("正在连接主机", "", "连接中", false);
  } else {
    if (!source) connect();
    requestWakeLock();
  }
}
document.addEventListener("visibilitychange", followVisibility);
window.addEventListener("pageshow", (e) => { if (e.persisted) connect(); });
followVisibility();

let speechSource;
let speechExpiry;
function followSpeech() {
  speechSource?.close();
  speechSource = undefined;
  clearTimeout(speechExpiry);
  put("heard", "等待人声");
  if (!el("speech-panel").open || document.hidden) return;
  const stream = speechSource = new EventSource("/speech-events");
  stream.addEventListener("state", (e) => {
    if (speechSource !== stream) return;
    const state = JSON.parse(e.data);
    clearTimeout(speechExpiry);
    put("heard", state.src || state.message || "等待人声");
    if (state.src) speechExpiry = setTimeout(() => put("heard", "等待人声"), 5500);
  });
  stream.onerror = () => { if (speechSource === stream) put("heard", "正在重新连接主机"); };
}
el("speech-panel").addEventListener("toggle", followSpeech);
document.addEventListener("visibilitychange", followSpeech);

const landscapeQuery = window.matchMedia("(orientation: landscape)");
const narrowLandscapeQuery = window.matchMedia("(orientation: landscape) and (max-width: 639px)");

function enforceSingleLandscapePanel(preferred) {
  if (!landscapeQuery.matches) return;
  let kept = false;
  for (const [panelId] of panelBindings) {
    const panel = el(panelId);
    if (!panel.open) continue;
    if ((preferred && panel === preferred) || (!preferred && !kept)) {
      kept = true;
    } else {
      panel.open = false;
    }
  }
}

for (const [panelId, btnId] of panelBindings) {
  const panel = el(panelId);
  const btn = el(btnId);
  panel.addEventListener("toggle", () => {
    if (panel.open) enforceSingleLandscapePanel(panel);
    syncPanelsUI();
  });
  btn.addEventListener("click", () => {
    if (panel.hidden) return;
    const willOpen = !panel.open;
    if (willOpen) enforceSingleLandscapePanel(panel);
    panel.open = willOpen;
    syncPanelsUI();
    if (narrowLandscapeQuery.matches) {
      if (willOpen) {
        requestAnimationFrame(() => panel.scrollIntoView({ block: "nearest", behavior: scrollBehavior() }));
      } else {
        window.scrollTo({ top: 0, behavior: scrollBehavior() });
      }
    }
  });
}

landscapeQuery.addEventListener("change", () => {
  enforceSingleLandscapePanel();
  syncPanelsUI();
});
syncPanelsUI();

const fullscreenButton = el("toggle-fullscreen");
fullscreenButton.hidden = navigator.standalone === true || window.matchMedia("(display-mode: standalone)").matches;

function syncFullscreenUI() {
  const active = Boolean(document.fullscreenElement || document.webkitFullscreenElement);
  put("toggle-fullscreen", active ? "退出全屏" : "全屏");
  fullscreenButton.classList.toggle("is-active", active);
  put("fullscreen-hint", "");
}

function showFullscreenHint() {
  const canAddToHomeScreen = navigator.maxTouchPoints > 0 && "standalone" in navigator;
  put("fullscreen-hint", canAddToHomeScreen
    ? "在 Safari 选择「分享 → 添加到主屏幕」，再从主屏幕打开字幕。"
    : "浏览器未能切换全屏，请试试浏览器菜单里的全屏功能。");
}

fullscreenButton.addEventListener("click", async () => {
  try {
    if (document.fullscreenElement) await document.exitFullscreen();
    else if (document.webkitFullscreenElement) await document.webkitExitFullscreen();
    else if (document.fullscreenEnabled) await document.documentElement.requestFullscreen({navigationUI: "hide"});
    else if (document.webkitFullscreenEnabled) await document.documentElement.webkitRequestFullscreen();
    else showFullscreenHint();
  } catch {
    showFullscreenHint();
  }
});
document.addEventListener("fullscreenchange", syncFullscreenUI);
document.addEventListener("webkitfullscreenchange", syncFullscreenUI);
document.addEventListener("webkitfullscreenerror", showFullscreenHint);
