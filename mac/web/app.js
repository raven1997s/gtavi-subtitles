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
let offset = 0;
const offsetKey = "gtavi-subtitle-offset-ms";

function put(id, value) {
  const node = el(id);
  if (node.textContent !== value) node.textContent = value;
}

function idle(title, detail, connection, online) {
  clearTimeout(timer);
  clearTimeout(anchorExpiry);
  trackKey = "";
  cues = [];
  lastCue = undefined;
  lastPos = -Infinity;
  el("cue-list").replaceChildren();
  el("transcript").hidden = true;
  el("transcript").open = false;
  el("captions").hidden = true;
  el("metadata").hidden = true;
  el("idle").hidden = false;
  put("zh", "");
  put("src", "");
  put("speaker", "");
  put("idle-title", title);
  put("idle-detail", detail);
  el("connection").lastElementChild.textContent = connection;
  el("connection").classList.toggle("online", online);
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
    put("zh", cue?.zh || "");
    put("src", cue?.src || "");
    put("speaker", cue?.speaker || "");
    el("speaker").hidden = !cue?.speaker;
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
  if (state.status !== "locked") {
    if (state.status === "error") idle("Mac 识别服务异常", state.message || "", "主机异常", false);
    else if (state.status === "ended") idle("收音已结束", state.message || "", "已结束", false);
    else idle("等待游戏声音", state.message || "Mac 正在监听，识别后将自动显示双语字幕。", "监听中", true);
    return;
  }
  if (!Object.hasOwn(names, state.lib) || !(state.track > 0) || !Number.isFinite(state.pos)) {
    idle("等待识别结果", "Mac 的字幕状态暂不可用。", "等待同步", false);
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
    put("library", names[state.lib]);
    const title = (state.title || "").trim();
    put("title", title === names[state.lib] ? "" : title);
    el("idle").hidden = true;
    el("captions").hidden = false;
    el("metadata").hidden = false;
    el("transcript").hidden = !cues.length;
    if (!cues.length) el("transcript").open = false;
    el("connection").lastElementChild.textContent = "已锁定";
    el("connection").classList.add("online");
  }
  // A silent Wi-Fi drop may precede EventSource.onerror by many seconds.
  clearTimeout(anchorExpiry);
  anchorExpiry = setTimeout(connect, 3000);
  anchorTime = performance.now();
  anchorPos = state.pos;
  if (fullSnapshot && el("transcript").open) fillTranscript();
  else render();
}

function connect() {
  source?.close();
  idle("正在连接 Mac", "", "连接中", false);
  source = new EventSource("/events");
  const stream = source;
  stream.addEventListener("state", (e) => {
    if (source !== stream) return;
    try {
      update(JSON.parse(e.data));
    } catch {
      idle("等待识别结果", "未能读取 Mac 的字幕状态。", "等待同步", false);
    }
  });
  stream.onerror = () => {
    if (source === stream) idle("与 Mac 的连接中断", "请确认 Mac 服务仍在运行，并连接同一局域网。页面会自动重连。", "重连中", false);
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
el("reset").addEventListener("click", () => { setOffset(0); saveOffset(); });
el("transcript").addEventListener("toggle", fillTranscript);
function followVisibility() {
  if (document.hidden) {
    source?.close();
    source = undefined;
    idle("正在连接 Mac", "", "连接中", false);
  } else if (!source) connect();
}
document.addEventListener("visibilitychange", followVisibility);
window.addEventListener("pageshow", (e) => { if (e.persisted) connect(); });
followVisibility();
