"use strict";
const token = location.hash.slice(1);
const button = document.querySelector("#toggle");
const statusText = document.querySelector("#status");
const levelFill = document.querySelector("#level-fill");
const levelText = document.querySelector("#level-text");
if (!token || !navigator.mediaDevices || !window.AudioWorkletNode) {
  button.disabled = true;
  statusText.textContent = "请在运行 Docker 的电脑上打开终端打印的完整 localhost 收音链接；远程麦克风需要受信任的 HTTPS。";
}
let active;

function setLevel(db) {
  if (!levelFill || !levelText) return;
  if (db === null || !Number.isFinite(db)) {
    levelFill.style.width = "0%";
    levelText.textContent = "未收音";
    return;
  }
  const pct = Math.max(0, Math.min(100, Math.round(((db + 70) / 70) * 100)));
  levelFill.style.width = pct + "%";
  if (db < -62) levelText.textContent = "静音";
  else if (db < -42) levelText.textContent = `偏小 (${Math.round(db)} dB)`;
  else if (db > -6) levelText.textContent = `过大 (${Math.round(db)} dB)`;
  else levelText.textContent = `正常 (${Math.round(db)} dB)`;
}

function measureDb(buffer) {
  const view = new Int16Array(buffer);
  if (!view.length) return -90;
  let sum = 0;
  const step = Math.max(1, Math.floor(view.length / 512));
  let count = 0;
  for (let i = 0; i < view.length; i += step) {
    const v = view[i] / 32768;
    sum += v * v;
    count++;
  }
  const rms = Math.sqrt(sum / Math.max(1, count));
  return rms > 1e-6 ? 20 * Math.log10(rms) : -90;
}

async function post(action, session, body, seq, extraHeaders = {}) {
  const headers = {"Authorization": "Bearer " + token, ...extraHeaders};
  if (session) headers["X-Session"] = session;
  if (seq !== undefined) headers["X-Sequence"] = String(seq);
  const r = await fetch("/input/" + action, {method: "POST", headers, body, signal: AbortSignal.timeout(6000)});
  if (!r.ok) throw Error((await r.text()) || "主机连接失败");
  return r;
}
async function stop(s, message) {
  if (active !== s) return;
  active = null;
  button.disabled = true;
  setLevel(null);
  s.stream?.getTracks().forEach(t => t.stop());
  if (s.ctx) await s.ctx.close().catch(()=>{});
  if (s.id) await post("stop", s.id).catch(()=>{});
  button.textContent = "开始收音";
  button.disabled = false;
  statusText.textContent = message;
}
async function send(s) {
  if (s.busy) return;
  s.busy = true;
  try {
    while (s.queue.length && active === s) await post("pcm", s.id, s.queue.shift(), s.seq++);
  } catch(e) { await stop(s, e.message); }
  finally { s.busy = false; }
}
button.onclick = async () => {
  if (active) return stop(active, "收音已停止");
  button.disabled = true;
  const s = active = {queue: [], seq: 0};
  try {
    s.ctx = new AudioContext({sampleRate: 48000});
    await s.ctx.resume();
    const rate = Math.round(s.ctx.sampleRate);
    if (rate < 8000 || rate > 192000) throw Error("浏览器音频采样率不受支持：" + rate + " Hz");
    s.stream = await navigator.mediaDevices.getUserMedia({audio: {channelCount: {ideal: 2}, echoCancellation: false, noiseSuppression: false, autoGainControl: false}});
    await s.ctx.audioWorklet.addModule("/input/pcm.js");
    const settings = await (await post("start", undefined, undefined, undefined, {"X-Sample-Rate": String(rate)})).json();
    s.id = settings.session;
    const input = s.ctx.createMediaStreamSource(s.stream);
    const work = new AudioWorkletNode(s.ctx, "pcm-recorder", {processorOptions: {channels: settings.channels}});
    input.connect(work).connect(s.ctx.destination);
    work.port.onmessage = e => {
      if (active !== s) return;
      setLevel(measureDb(e.data));
      if (s.queue.length >= 15) return void stop(s, "网络拥堵，收音已停止。请重新开始。");
      s.queue.push(e.data); void send(s);
    };
    s.stream.getAudioTracks()[0].onended = () => void stop(s, "音频设备已断开");
    s.input = input; s.work = work;
    button.textContent = "停止收音"; button.disabled = false;
    statusText.textContent = `正在向识别主机发送声音（${rate} Hz）。保持此页面打开。`;
  } catch(e) { await stop(s, e.message); }
};
