// cosmic live: the page's UI alone. htmx draws what the server sends (the view, the state dot, the transcript) and
// posts typed lines; this file only captures the microphone and camera, marks what changed in the view, and keys.
// Hearing, batching, turns and the view itself live in cosmic.
"use strict";
(() => {
  const $ = (id) => document.getElementById(id);
  const view = $("view"), line = $("line"), mic = $("mic"), cam = $("cam"), log = $("log"), say = $("say");

  // Mark what changed in the view: the top-level parts whose markup differs from before the swap.
  let before = new Map();
  const keyOf = (n, i) => n.id ? "#" + n.id : "@" + i;
  document.body.addEventListener("htmx:sseBeforeMessage", (e) => {
    if (e.detail.type !== "view") return;
    before = new Map([...view.children].map((n, i) => [keyOf(n, i), n.outerHTML]));
  });
  document.body.addEventListener("htmx:afterSettle", (e) => {
    if (e.target === log) { log.scrollTop = log.scrollHeight; return; }
    if (e.target !== view) return;
    [...view.children].forEach((n, i) => {
      if (before.get(keyOf(n, i)) === n.outerHTML) return;
      n.classList.add("fresh");
      setTimeout(() => n.classList.remove("fresh"), 60);
    });
    document.body.classList.toggle("drawn", view.children.length > 0);
    if (view.children.length > 0) picture();
  });
  document.body.classList.toggle("drawn", view.children.length > 0);
  document.body.addEventListener("htmx:afterRequest", (e) => { if (e.target === say) say.reset(); });

  // The viewport, told to the server at the start and after each resize settles: the agent fits the view to it.
  let sized = null;
  const size = () => fetch("/live/viewport", { method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ w: window.innerWidth, h: window.innerHeight, dpr: window.devicePixelRatio,
      touch: matchMedia("(pointer: coarse)").matches }) });
  window.addEventListener("resize", () => { clearTimeout(sized); sized = setTimeout(size, 500); });
  size();

  // The view as this screen shows it, drawn by the page itself (SVG foreignObject on a canvas) and sent to cosmic,
  // so the agent sees its layout on the person's real device. Where the browser refuses (a tainted canvas), cosmic
  // falls back to its headless browser.
  let css = null;
  const styles = async () => {
    if (css) return css;
    let text = await (await fetch("/static/live.css")).text();
    for (const url of new Set(text.match(/\/fonts\/[\w.-]+\.woff2/g) || [])) {
      const blob = await (await fetch(url)).blob();
      const data = await new Promise((ok) => { const r = new FileReader(); r.onload = () => ok(r.result); r.readAsDataURL(blob); });
      text = text.split(url).join(data);
    }
    return (css = text);
  };
  let picturing = null;
  const picture = () => { clearTimeout(picturing); picturing = setTimeout(sendPicture, 800); };
  const sendPicture = async () => {
    try {
      const w = view.clientWidth, h = Math.min(view.scrollHeight, window.innerHeight * 2);
      if (!w || !h) return;
      const markup = new XMLSerializer().serializeToString(view.cloneNode(true));
      const bg = getComputedStyle(document.body).backgroundColor;
      const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}"><foreignObject width="100%" height="100%">` +
        `<div xmlns="http://www.w3.org/1999/xhtml" style="width:${w}px;height:${h}px;overflow:hidden;background:${bg};color:#e6edf3;font:400 16px/1.5 'IBM Plex Sans',system-ui,sans-serif">` +
        `<style>${(await styles()).replace(/<\//g, "<\\/")}</style>${markup}</div></foreignObject></svg>`;
      const img = new Image();
      img.src = "data:image/svg+xml;charset=utf-8," + encodeURIComponent(svg);
      await img.decode();
      const canvas = document.createElement("canvas");
      canvas.width = w; canvas.height = h;
      canvas.getContext("2d").drawImage(img, 0, 0);
      const blob = await new Promise((ok, no) => { try { canvas.toBlob(ok, "image/png"); } catch (err) { no(err); } });
      if (blob) await fetch("/live/picture", { method: "POST", headers: { "content-type": "image/png" }, body: blob });
    } catch (err) { console.warn("view picture:", err); }
  };

  const toggleLog = () => { log.hidden = !log.hidden; log.scrollTop = log.scrollHeight; };
  $("logbtn").addEventListener("click", toggleLog);
  const hint = (text) => { line.placeholder = text; };

  // The microphone: raw 16 kHz samples, sent about every 250 ms; the server finds the pauses.
  let audio = null, pending = [], pendingBytes = 0;
  const flush = () => {
    if (!pendingBytes) return;
    const body = new Uint8Array(pendingBytes);
    let at = 0;
    for (const b of pending) { body.set(new Uint8Array(b), at); at += b.byteLength; }
    pending = []; pendingBytes = 0;
    fetch("/live/audio", { method: "POST", headers: { "content-type": "application/octet-stream" }, body })
      .then((r) => { if (r.status === 409) { listen(false); hint("No speech model here: start live with --speech. Type instead."); } });
  };
  const listen = async (on) => {
    mic.setAttribute("aria-pressed", String(on));
    if (on && !audio) {
      try {
        const stream = await navigator.mediaDevices.getUserMedia({ audio: { channelCount: 1, echoCancellation: true, noiseSuppression: true, autoGainControl: true } });
        const ctx = new AudioContext({ sampleRate: 16000 });
        await ctx.audioWorklet.addModule("/static/mic.js");
        const node = new AudioWorkletNode(ctx, "mic");
        node.port.onmessage = (m) => {
          pending.push(m.data.samples); pendingBytes += m.data.samples.byteLength;
          mic.style.setProperty("--level", Math.min(1, m.data.peak * 3).toFixed(2));
        };
        ctx.createMediaStreamSource(stream).connect(node);
        audio = { stream, ctx, timer: setInterval(flush, 250) };
        hint("Listening. Talk, or type.");
      } catch (err) {
        mic.setAttribute("aria-pressed", "false");
        hint("Microphone: " + err.message);
      }
    } else if (!on && audio) {
      clearInterval(audio.timer); flush();
      audio.stream.getTracks().forEach((t) => t.stop());
      audio.ctx.close();
      audio = null;
      mic.style.removeProperty("--level");
      hint("Type, or press the mic and talk.");
    }
  };
  mic.addEventListener("click", () => listen(!audio));

  // The camera: a small frame every few seconds while on; the server sends the newest with the next turn.
  let stream = null, timer = null;
  const video = $("video"), canvas = document.createElement("canvas");
  const snap = () => {
    if (!video.videoWidth) return;
    const scale = Math.min(1, 640 / video.videoWidth);
    canvas.width = Math.round(video.videoWidth * scale);
    canvas.height = Math.round(video.videoHeight * scale);
    canvas.getContext("2d").drawImage(video, 0, 0, canvas.width, canvas.height);
    canvas.toBlob((b) => b && fetch("/live/frame", { method: "POST", headers: { "content-type": "image/jpeg" }, body: b }), "image/jpeg", 0.7);
  };
  const camera = async (on) => {
    cam.setAttribute("aria-pressed", String(on));
    if (on) {
      try {
        stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: "environment" }, audio: false });
        video.srcObject = stream;
        await video.play();
        snap();
        timer = setInterval(snap, 3000);
      } catch (err) { hint("Camera: " + err.message); cam.setAttribute("aria-pressed", "false"); }
    } else {
      clearInterval(timer);
      stream && stream.getTracks().forEach((t) => t.stop());
      stream = null;
    }
  };
  cam.addEventListener("click", () => camera(cam.getAttribute("aria-pressed") !== "true"));

  document.addEventListener("keydown", (e) => {
    if (e.target === line || e.metaKey || e.ctrlKey || e.altKey) return;
    if (e.key === "m") mic.click();
    else if (e.key === "c") cam.click();
    else if (e.key === "`") toggleLog();
    else if (e.key === "/") { e.preventDefault(); line.focus(); }
  });
})();
