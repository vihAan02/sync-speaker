// Usage: node shoot.mjs <dist dir> <out dir>. Drives headless Chrome over CDP with a stubbed WebSocket.
import { spawn } from "node:child_process";
import { createServer } from "node:http";
import { mkdirSync, readFileSync, writeFileSync, existsSync, rmSync, mkdtempSync } from "node:fs";
import { join, extname } from "node:path";
import { tmpdir } from "node:os";
const [dist, out, part] = process.argv.slice(2);
mkdirSync(out, { recursive: true });
const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".woff2": "font/woff2" };
const server = createServer((q, r) => {
  const p = join(dist, q.url === "/" ? "index.html" : q.url.split("?")[0]);
  if (!existsSync(p)) return r.writeHead(404).end();
  r.writeHead(200, { "content-type": types[extname(p)] ?? "application/octet-stream" }).end(readFileSync(p));
}).listen(0, "127.0.0.1");
await new Promise((r) => server.once("listening", r));
const base = `http://127.0.0.1:${server.address().port}/`;
const profile = mkdtempSync(join(tmpdir(), "shoot-"));
const chrome = spawn("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
  ["--headless=new", "--remote-debugging-port=0", `--user-data-dir=${profile}`, "--no-first-run", "--hide-scrollbars", "--disable-gpu", "--disable-partial-raster", "--disable-lcd-text", "--disable-skia-runtime-opts", "--num-raster-threads=1", "--force-color-profile=srgb", "about:blank"], { stdio: ["ignore", "ignore", "pipe"] });
const wsURL = await new Promise((res) => { let b = ""; chrome.stderr.on("data", (d) => { b += d; const m = b.match(/ws:\/\/\S+/); if (m) res(m[0]); }); });
const port = new URL(wsURL).port;
const page = (await (await fetch(`http://127.0.0.1:${port}/json/list`)).json()).find((t) => t.type === "page");
const ws = new WebSocket(page.webSocketDebuggerUrl); await new Promise((r) => (ws.onopen = r));
let id = 0; const wait = new Map(); const logs = [];
ws.onmessage = (e) => { const m = JSON.parse(e.data); if (m.id) { const w = wait.get(m.id); wait.delete(m.id); m.error ? w.rej(new Error(JSON.stringify(m.error))) : w.res(m.result); } else if (m.method === "Runtime.exceptionThrown") logs.push("EXC " + m.params.exceptionDetails.exception?.description); else if (m.method === "Runtime.consoleAPICalled" && m.params.type === "error") logs.push("ERR " + JSON.stringify(m.params.args.map((a) => a.value ?? a.description))); };
const cdp = (method, params = {}) => new Promise((res, rej) => { wait.set(++id, { res, rej }); ws.send(JSON.stringify({ id, method, params })); });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const js = async (expression) => { const r = await cdp("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true }); if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description); return r.result.value; };
await cdp("Page.enable"); await cdp("Runtime.enable"); await cdp("Accessibility.enable");
await cdp("Page.addScriptToEvaluateOnNewDocument", { source: `
  window.__sent = [];
  window.WebSocket = class { static OPEN = 1; constructor(u){ this.readyState = 0; window.__ws = this; if (!window.__refuse) setTimeout(() => { this.readyState = 1; this.onopen?.(); }, 0); else setTimeout(() => { this.readyState = 3; this.onclose?.(); }, 0); }
    send(d){ window.__sent.push(d); } close(){ this.readyState = 3; } };
  window.__push = (m) => window.__ws.onmessage({ data: JSON.stringify(m) });
  if (location.hash.includes("refuse")) window.__refuse = true;` });

const playout = (o = {}) => ({ locked: true, errorMs: 0.12, ratioPpm: -34, bufferMs: 243, delayMs: 2.2, gain: 0.69, mixL: 1, mixR: 0, peakDb: -12, underruns: 0, resyncs: 1, outputLatencyMs: 11.4, trimMs: 0, ...o });
const nodeA = (o = {}) => ({ speaker: "A", name: "MacBook Pro", role: "leader", connected: true, clock: { offsetMs: 0, jitterMs: 0, rttMs: 0, skewPpm: 0, samples: 1 }, playout: playout(), target: { delaySeconds: 0.0022, gain: 0.69, channel: "L" }, ...o });
const nodeB = (o = {}) => ({ speaker: "B", name: "MacBook Air with a really long computer name that truncates", role: "follower", connected: true, clock: { offsetMs: 12.3, jitterMs: 0.612, rttMs: 3.1, skewPpm: 14.2, samples: 80 }, playout: playout({ errorMs: -0.31, trimMs: 3.02, underruns: 4 }), target: { delaySeconds: 0, gain: 1, channel: "R" }, ...o });
const state = (o = {}) => ({ leaderName: "MacBook Pro", nodes: [nodeA(), nodeB()], room: { speakers: { A: { x: -1, z: 0 }, B: { x: 1, z: 0.2 } }, listener: { x: 0.4, z: 1.7 }, head: { x: 0.5, z: 2.05 }, forward: { x: -0.2, z: -0.98 }, locked: false, tracking: "normal", poseAgeMs: 40, anchored: true }, spatialMode: "sweetSpot", playoutLatencyMs: 300, masterVolume: 0.7, music: { running: true, state: "playing", name: "Song One", artist: "Artist", album: "Album", duration: 215.4, position: 61.2, volume: 64 }, capture: { active: true, sampleRate: 48000, levelDb: -18, dropped: 0 }, calibration: { status: "done", message: "Follower trim adjusted", baselineMeters: 2.004, residualMs: 3.02 }, ...o });
const idle = state({ nodes: [nodeA()], room: { speakers: { A: { x: -0.75, z: 0 }, B: { x: 0.75, z: 0 } }, locked: false, tracking: "disconnected", anchored: false }, spatialMode: "off", music: { running: false, state: "stopped" }, capture: { active: false, sampleRate: 0, levelDb: -120, dropped: 0 }, calibration: { status: "idle" } });
const broken = state({ nodes: [nodeA({ playout: playout({ locked: false }) }), nodeB({ connected: false })], room: { speakers: {}, locked: false, tracking: "waiting", anchored: false }, music: { running: true, state: "paused", name: "Paused Song", artist: "", album: "", volume: 20 }, capture: { active: false, sampleRate: 48000, levelDb: -120, dropped: 3, error: "AudioHardwareCreateProcessTap failed: OSStatus 560947818 '!obj'" }, calibration: { status: "failed", message: "Follower did not report back" } });
const running = state({ nodes: [nodeA(), nodeB({ playout: playout({ errorMs: 2.4 }) })], room: { ...state().room, tracking: "limited", locked: true }, music: { running: true, state: "stopped", volume: 30 }, capture: { active: true, sampleRate: 44100, levelDb: -30, dropped: 12 }, calibration: { status: "running", message: "Listening for chirps…", residualMs: 0.2 } });
const stale = state({ room: { speakers: { A: { x: -1, z: 0 }, B: { x: 1, z: 0.2 } }, listener: { x: 0.4, z: 1.7 }, locked: false, tracking: "notAvailable", poseAgeMs: 9000, anchored: true }, spatialMode: "off" });
const states = { full: state(), idle, broken, running, stale };

const ax = async () => { const { nodes: all } = await cdp("Accessibility.getFullAXTree"); const byId = new Map(all.map((n) => [n.nodeId, n])); const nodes = []; const visit = (n) => { if (!n) return; nodes.push(n); (n.childIds ?? []).forEach((id) => visit(byId.get(id))); }; visit(all[0]); return nodes.filter((n) => !n.ignored && !["none", "generic", "InlineTextBox"].includes(n.role?.value)).map((n) => [n.role?.value, n.name?.value, n.value?.value, ...(n.properties ?? []).filter((p) => ["checked", "selected", "disabled", "expanded", "valuemin", "valuemax", "valuetext", "modal", "live", "pressed"].includes(p.name)).map((p) => `${p.name}=${p.value.value}`)].join("|")).join("\n"); };
const shots = [];
const shoot = async (name, { settle = 350 } = {}) => {
  await sleep(settle);
  const { data } = await cdp("Page.captureScreenshot", { format: "png", captureBeyondViewport: false });
  writeFileSync(join(out, name + ".png"), Buffer.from(data, "base64"));
  writeFileSync(join(out, name + ".ax.txt"), await ax());
  shots.push(name);
};
const center = (sel, nth = 0) => js(`(() => { const e = [...document.querySelectorAll(${JSON.stringify(sel)})][${nth}]; e.scrollIntoView({block:"center"}); const r = e.getBoundingClientRect(); return [r.x + r.width/2, r.y + r.height/2]; })()`);
const byText = (text) => js(`(() => { const e = [...document.querySelectorAll("button,[role=radio],[role=tab]")].find((b) => (b.textContent.trim() || b.ariaLabel) === ${JSON.stringify(text)} || b.ariaLabel === ${JSON.stringify(text)}); if (!e) throw new Error("no " + ${JSON.stringify(text)}); e.scrollIntoView({block:"center"}); const r = e.getBoundingClientRect(); return [r.x + r.width/2, r.y + r.height/2]; })()`);
const mouse = (type, [x, y], extra = {}) => cdp("Input.dispatchMouseEvent", { type, x, y, button: type === "mouseMoved" ? "none" : "left", clickCount: 1, ...extra });
const click = async (p) => { await mouse("mouseMoved", p); await mouse("mousePressed", p); await mouse("mouseReleased", p); };
const away = () => mouse("mouseMoved", [1, 1]);
const key = async (k, code) => { await cdp("Input.dispatchKeyEvent", { type: "keyDown", key: k, code: k, windowsVirtualKeyCode: code }); await cdp("Input.dispatchKeyEvent", { type: "keyUp", key: k, code: k, windowsVirtualKeyCode: code }); };
const load = async (hash, s) => { await cdp("Page.navigate", { url: "about:blank" }); await cdp("Page.navigate", { url: base + hash }); await sleep(300); await js("document.fonts.ready.then(() => 1)"); if (s) await js(`__push({state: ${JSON.stringify(s)}})`); };

const configs = [["light", "reduce", 390, 844], ["dark", "reduce", 390, 844], ["light", "reduce", 1100, 900], ["dark", "no-preference", 390, 844]];
const [cfg, half] = part.split("");
for (const [scheme, motion, w, h] of cfg === "s" ? [] : [configs[+cfg]]) {
  await cdp("Emulation.setDeviceMetricsOverride", { width: w, height: h, deviceScaleFactor: 2, mobile: false });
  await cdp("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: scheme }, { name: "prefers-reduced-motion", value: motion }] });
  const tag = `${scheme}-${motion === "reduce" ? "still" : "moving"}-${w}`;
  const settle = motion === "reduce" ? 150 : 1400;
  const still = motion === "reduce";
  if (half !== "b") for (const [name, s] of Object.entries(states)) for (const tab of ["play", "room", "speakers"]) {
    if (!still && tab === "play" && s.music.state === "playing") continue; // cover drifts forever
    if (!still && tab === "play" && s.capture.levelDb > -55) continue;
    if (!still && tab === "speakers" && name === "running") continue; // pulse bars loop
    await load(tab === "play" ? "" : `#${tab}`, s); await shoot(`${tag}-${name}-${tab}`, { settle });
    if (tab !== "play") { await js("scrollTo(0, 1e6)"); await shoot(`${tag}-${name}-${tab}-bottom`, { settle: 100 }); }
  }
  if (!still) continue;
  if (half !== "b") {
  await load("", null); await shoot(`${tag}-loading`, { settle: 100 });
  await load("#refuse", null); await sleep(200); await shoot(`${tag}-offline-nostate`, { settle: 100 });
  await load("", states.full); await js("__refuse = true; __ws.onclose(); 1"); await shoot(`${tag}-offline-state`);
  // Library sheet
  await load("", states.full); await click(await byText("Search library and playlists")); await away(); await shoot(`${tag}-library-loading`, { settle: 500 });
  await js(`__push({reply: {playlists: {_0: ["Morning", "Focus", "A very long playlist name that should be truncated at the end of the row somewhere"]}}})`); await shoot(`${tag}-library-playlists`);
  await click(await center("input[name=q]")); await cdp("Input.insertText", { text: "abba" }); await key("Enter", 13); await cdp("Input.dispatchKeyEvent", { type: "char", text: "\r" }); await sleep(100);
  await js(`document.querySelector("form").requestSubmit(); 1`); await shoot(`${tag}-library-pending`, { settle: 200 });
  await js(`__push({reply: {searchResults: {query: "abba", tracks: [{id: "1F", name: "Waterloo", artist: "ABBA", album: "Waterloo"}, {id: "2F", name: "SOS", artist: "ABBA", album: ""}]}}})`); await shoot(`${tag}-library-results`);
  await js(`__push({reply: {searchResults: {query: "zzz", tracks: []}}})`); await shoot(`${tag}-library-empty`);
  await key("Tab", 9); await shoot(`${tag}-library-tab`, { settle: 120 });
  await key("Escape", 27); await shoot(`${tag}-library-closed`, { settle: 500 });
  await js(`__push({reply: {error: {_0: "AppleScript error"}}})`); await shoot(`${tag}-toast`, { settle: 700 });
  }
  if (half === "a") continue;
  // Hover, focus, press
  for (const [tab, labels] of [["play", ["Previous track", "Pause", "Search library and playlists"]], ["room", ["Off", "Sweet spot"]], ["speakers", ["Details Less", "Calibrate", "Reset trim"]]]) {
    await load(tab === "play" ? "" : `#${tab}`, states.full);
    for (const l of labels) { const p = await (l === "Details Less" ? js(`(() => { const e = document.querySelector("[aria-expanded]"); e.scrollIntoView({block:"center"}); const r = e.getBoundingClientRect(); return [r.x + r.width/2, r.y + r.height/2]; })()`) : byText(l)); await mouse("mouseMoved", p); await shoot(`${tag}-hover-${tab}-${l.replaceAll(" ", "_")}`, { settle: 120 }); await mouse("mousePressed", p); await shoot(`${tag}-press-${tab}-${l.replaceAll(" ", "_")}`, { settle: 120 }); await mouse("mouseReleased", p); await away(); await shoot(`${tag}-after-${tab}-${l.replaceAll(" ", "_")}`, { settle: 350 }); }
    await load(tab === "play" ? "" : `#${tab}`, states.full); await js("scrollTo(0,0)");
    for (let i = 0; i < 9; i++) { await key("Tab", 9); await shoot(`${tag}-focus-${tab}-${i}`, { settle: 80 }); }
  }
  // Slider drag and tab switches
  await load("", states.full); const t = await center("[role=slider]"); await mouse("mouseMoved", t); await shoot(`${tag}-slider-hover`, { settle: 120 }); await mouse("mousePressed", t); await mouse("mouseMoved", [t[0] - 60, t[1]], { buttons: 1, button: "left" }); await shoot(`${tag}-slider-drag`, { settle: 120 }); await mouse("mouseReleased", [t[0] - 60, t[1]]); await away();
  for (const l of ["Room", "Speakers", "Play"]) { await click(await byText(l)); await away(); await shoot(`${tag}-tab-${l}`, { settle: 500 }); }
}
if (cfg === "s") {
// Commands each control sends (throttling makes counts vary, so keep unique messages in order).
await cdp("Emulation.setDeviceMetricsOverride", { width: 390, height: 844, deviceScaleFactor: 1, mobile: false });
await load("", states.full);
const sent = {};
const grab = async (label, act) => { await js("__sent.length = 0"); await act(); await sleep(400); sent[label] = await js("[...new Set(__sent)]"); };
for (const l of ["Previous track", "Pause", "Next track"]) await grab(l, async () => click(await byText(l)));
await grab("volume keys", async () => { await js(`document.querySelector("[role=slider]").focus()`); await key("ArrowLeft", 37); });
await grab("open library", async () => click(await byText("Search library and playlists")));
await js(`__push({reply: {playlists: {_0: ["Morning"]}}})`); await sleep(200);
await grab("playlist", async () => click(await byText("Morning"))); await sleep(500);
await click(await byText("Room")); await sleep(300); await grab("mode off", async () => click(await byText("Off"))); await grab("mode same", async () => click(await byText("Sweet spot")));
await click(await byText("Speakers")); await sleep(300);
await grab("calibrate", async () => click(await byText("Calibrate"))); await grab("reset", async () => click(await byText("Reset trim")));
await grab("latency", async () => { await js(`document.querySelectorAll("[role=slider]")[0].focus()`); await key("ArrowRight", 39); });
await grab("music volume", async () => { await js(`document.querySelectorAll("[role=slider]")[1].focus()`); await key("ArrowRight", 39); });
writeFileSync(join(out, "sent.json"), JSON.stringify(sent, null, 1));
}
writeFileSync(join(out, `console-${part}.txt`), [...new Set(logs)].join("\n"));
console.log(`${shots.length} shots, ${logs.length} console errors`);
chrome.kill(); server.close(); process.exit(0);
