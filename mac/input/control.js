"use strict";
const token = location.hash.slice(1);
const button = document.querySelector("#toggle");
const statusText = document.querySelector("#status");
if (!token || !navigator.mediaDevices || !window.AudioWorkletNode) {
  button.disabled = true;
  statusText.textContent = "请在运行 Docker 的电脑上打开终端打印的完整 localhost 收音链接；远程麦克风需要受信任的 HTTPS。";
}
let active;
async function post(action, session, body, seq) {
  const headers = {"Authorization": "Bearer " + token};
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
    if (s.ctx.sampleRate !== 48000) throw Error("浏览器无法提供 48 kHz 音频");
    s.stream = await navigator.mediaDevices.getUserMedia({audio: {channelCount: {ideal: 2}, echoCancellation: false, noiseSuppression: false, autoGainControl: false}});
    await s.ctx.audioWorklet.addModule("/input/pcm.js");
    const settings = await (await post("start")).json();
    s.id = settings.session;
    const input = s.ctx.createMediaStreamSource(s.stream);
    const work = new AudioWorkletNode(s.ctx, "pcm-recorder", {processorOptions: {channels: settings.channels}});
    input.connect(work).connect(s.ctx.destination);
    work.port.onmessage = e => {
      if (active !== s) return;
      if (s.queue.length >= 15) return void stop(s, "网络拥堵，收音已停止。请重新开始。");
      s.queue.push(e.data); void send(s);
    };
    s.stream.getAudioTracks()[0].onended = () => void stop(s, "音频设备已断开");
    s.input = input; s.work = work;
    button.textContent = "停止收音";button.disabled = false;
    statusText.textContent = "正在向识别主机发送声音。保持此页面打开。";
  } catch(e) { await stop(s, e.message); }
};
