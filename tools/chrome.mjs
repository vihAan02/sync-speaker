import { spawn } from "node:child_process"; import { mkdtempSync } from "node:fs"; import { tmpdir } from "node:os"; import { join } from "node:path";
/** Headless Chrome with sound muted. `page(url, {ua})` opens an isolated tab (own storage). */
export async function chrome(extra = []) {
  const p = spawn("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", ["--headless=new", "--remote-debugging-port=0", `--user-data-dir=${mkdtempSync(join(tmpdir(), "multi-"))}`, "--no-first-run", "--mute-audio", "--hide-scrollbars", ...extra, "about:blank"], { stdio: ["ignore", "ignore", "pipe"] });
  process.on("exit", () => p.kill());
  const url = await new Promise((res) => { let b = ""; p.stderr.on("data", (d) => { b += d; const m = b.match(/ws:\/\/\S+/); if (m) res(m[0]); }); });
  const ws = new WebSocket(url); await new Promise((r) => (ws.onopen = r)); let id = 0; const wait = new Map(), errors = [];
  ws.onmessage = (e) => { const m = JSON.parse(e.data); if (m.id) { const w = wait.get(m.id); wait.delete(m.id); m.error ? w.rej(new Error(JSON.stringify(m.error))) : w.res(m.result); } else if (m.method === "Runtime.exceptionThrown") errors.push(m.params.exceptionDetails.exception?.description ?? "?"); else if (m.method === "Runtime.consoleAPICalled" && m.params.type === "error") errors.push(m.params.args.map((a) => a.value ?? a.description).join(" ")); };
  const cdp = (method, params = {}, sessionId) => new Promise((res, rej) => { wait.set(++id, { res, rej }); ws.send(JSON.stringify({ id, method, params, sessionId })); });
  const page = async (url, { ua, width = 390, height = 800, scale = 2, init, dark, touch } = {}) => {
    const { browserContextId } = await cdp("Target.createBrowserContext"); const { targetId } = await cdp("Target.createTarget", { url: "about:blank", browserContextId });
    const { sessionId } = await cdp("Target.attachToTarget", { targetId, flatten: true }); const c = (m, q) => cdp(m, q, sessionId);
    await c("Page.enable"); await c("Runtime.enable"); if (ua) await c("Emulation.setUserAgentOverride", { userAgent: ua }); await c("Emulation.setDeviceMetricsOverride", { width, height, deviceScaleFactor: scale, mobile: !!touch });
    if (dark !== undefined) await c("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: dark ? "dark" : "light" }] });
    if (init) await c("Page.addScriptToEvaluateOnNewDocument", { source: init }); await c("Page.navigate", { url });
    const js = async (expression) => { const r = await c("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true, userGesture: true }); if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text); return r.result.value; };
    const shot = async (file) => { const { data } = await c("Page.captureScreenshot", { format: "png" }); (await import("node:fs")).writeFileSync(file, Buffer.from(data, "base64")); };
    return { js, shot, cdp: c, close: () => cdp("Target.closeTarget", { targetId }) }; };
  return { page, errors, kill: () => p.kill() };
}
/** Page script that keeps every scheduled buffer, so a test can see what was played and when. */
export const RECORD = `window.__played = []; { const start = AudioBufferSourceNode.prototype.start; AudioBufferSourceNode.prototype.start = function (when) { window.__ctx = this.context; window.__played.push({ when, l: this.buffer.getChannelData(0).slice(), r: this.buffer.getChannelData(1).slice() }); if (window.__played.length > 400) window.__played.shift(); return start.call(this, when); }; }
window.__bursts = () => { const out = [[], []], rate = __ctx.sampleRate; ["l", "r"].forEach((side, s) => { let last; for (const b of __played) for (let i = 0; i < b[side].length; i++) { const v = b[side][i]; if (Math.abs(v) < 0.002) continue; const t = b.when * 1000 + i / rate * 1000; if (!last || t - last.end > 60) out[s].push(last = { start: t, e: 0, et: 0, peak: 0 }); last.e += v * v; last.et += v * v * (t - last.start); last.end = t; last.peak = Math.max(last.peak, Math.abs(v)); } }); return out.map((l) => l.map((x) => ({ t: x.start + x.et / x.e, peak: x.peak }))); };
window.__gaps = () => { let n = 0; for (let i = 1; i < __played.length; i++) if (Math.abs(__played[i].when - __played[i - 1].when - __played[i - 1].l.length / __ctx.sampleRate) > 1e-6) n++; return n; };`;
export const IPHONE = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1";
export const TV = "Mozilla/5.0 (Web0S; Linux/SmartTV) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/94.0.4606.128 Safari/537.36 WebAppManager";
