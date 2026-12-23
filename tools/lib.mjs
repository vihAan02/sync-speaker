import { spawn, execFileSync } from "node:child_process"; import { copyFileSync, readFileSync, mkdirSync, writeFileSync, existsSync, rmSync } from "node:fs"; import http from "node:http";
export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const kids = new Set(); process.on("exit", () => kids.forEach((k) => k.kill()));
const dir = import.meta.dirname, build = `${dir}/builds/${process.env.BUILD ?? "all"}`; mkdirSync(dir + "/bin", { recursive: true });
/** Where pictures go: OUT, else out/ next to the tools. */
export const OUT = process.env.OUT ?? dir + "/out"; mkdirSync(OUT, { recursive: true });
const NAMES = { L: "Living Room Mac", F1: "Kitchen Mac", F2: "Office Mac", F3: "Studio Mac", F4: "Bedroom Mac", F5: "Hallway Mac", F6: "Garden Mac" }; mkdirSync(dir + "/dump", { recursive: true });
export function wipe(n) { try { execFileSync("defaults", ["delete", n], { stdio: "ignore" }); } catch {} }
export function cluster(port, web = build + "/www") {
  const names = [];
  const start = (n, args, extra = {}) => {
    const name = `multi-${port}-${n}`; if (!names.includes(name)) { names.push(name); wipe(name); copyFileSync(build + "/SyncSpeaker", `${dir}/bin/${name}`); }
    const p = spawn(`${dir}/bin/${name}`, args, { env: { ...process.env, SS_PORT: String(port), SS_TYPE: `_ss${port}._tcp`, SS_NAME: NAMES[n] ?? n, SS_DUMP: `${dir}/dump/${name}`, ...extra } });
    p.out = ""; p.stdout.on("data", (d) => (p.out += d)); p.stderr.on("data", (d) => (p.out += d)); p.on("exit", () => kids.delete(p)); kids.add(p); p.dump = `${dir}/dump/${name}`; return p; };
  const get = (p) => new Promise((ok) => http.get({ host: "127.0.0.1", port, path: p }, (r) => { const b = []; r.on("data", (d) => b.push(d)); r.on("end", () => ok({ s: r.statusCode, h: r.headers, b: Buffer.concat(b) })); }).on("error", (e) => ok({ s: e.code, b: "{}" })));
  const state = async () => JSON.parse((await get("/api/state")).b);
  const until = async (test, ms = 15000) => { const end = Date.now() + ms; let s; while (Date.now() < end) { s = await state(); try { if (test(s)) return s; } catch {} await sleep(200); } return s; };
  const ws = (p) => new Promise((ok, no) => { const s = new WebSocket(`ws://127.0.0.1:${port}${p}`); s.log = []; s.onmessage = (e) => typeof e.data === "string" && s.log.push(JSON.parse(e.data)); s.onopen = () => ok(s); s.onerror = no; });
  const stop = async () => { kids.forEach((k) => k.kill()); await sleep(300); names.forEach(wipe); };
  return { leader: (args = [], env) => start("L", ["--role", "leader", "--web-root", web, ...args], env), follower: (n, env) => start("F" + n, ["--role", "follower"], env), get, state, until, ws, stop };
}
/** Bursts each output rendered: [{engine, side, bursts: [ms]}], timed by the energy centroid of each burst. */
export function bursts(file, sinceMs = 0) {
  const b = readFileSync(file), engines = new Map();
  for (let o = 0; o + 24 <= b.length; ) { const id = b.readBigInt64LE(o), host = Number(b.readBigInt64LE(o + 8)), n = Number(b.readBigInt64LE(o + 16)); o += 24; if (o + n * 8 > b.length) break;
    if (!engines.has(id)) engines.set(id, [[], []]); if (host / 1e6 >= sinceMs) for (const side of [0, 1]) { const list = engines.get(id)[side];
      for (let f = 0; f < n; f++) { const v = b.readFloatLE(o + f * 8 + side * 4); if (Math.abs(v) > 0.002) { const t = host / 1e6 + f / 48; let last = list[list.length - 1]; if (!last || t - last.end > 60) list.push((last = { e: 0, et: 0, peak: 0, start: t })); last.e += v * v; last.et += v * v * (t - last.start); last.end = t; last.peak = Math.max(last.peak, Math.abs(v)); } } } o += n * 8; }
  return [...engines].map(([id, sides]) => ({ id: String(id), sides: sides.map((l) => l.map((x) => ({ t: x.start + x.et / x.e, peak: x.peak }))) }));
}
export const report = (rows) => { let bad = 0; for (const [n, ok, v] of rows) { if (!ok) bad++; console.log(`${ok ? "ok  " : "FAIL"} ${n}${v !== undefined ? `  (${typeof v === "string" ? v : JSON.stringify(v)})` : ""}`); } return bad; };
export const now = () => Number(process.hrtime.bigint()) / 1e6;
