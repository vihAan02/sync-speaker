// node run.mjs, after build.sh: every leader/follower pairing of main ("old") and the branch ("new"), same script of client actions, transcripts compared.
import { spawn, execFileSync } from "node:child_process"; import { copyFileSync, writeFileSync, readFileSync, rmSync, mkdirSync } from "node:fs"; import http from "node:http";
const sleep = (ms) => new Promise((r) => setTimeout(r, ms)); const kids = new Set();
process.on("exit", () => kids.forEach((k) => k.kill()));
const web = process.cwd() + "/www"; mkdirSync(web + "/assets", { recursive: true }); writeFileSync(web + "/index.html", "<h1>hi</h1>"); writeFileSync(web + "/assets/a.js", "1"); writeFileSync(web + "/assets/a.css", "a{}");
const VOL = new Set(["clock", "playout"]);
const shape = (v, k = "", inVol = false) => Array.isArray(v) ? v.map((x) => shape(x, k, inVol)) : v && typeof v === "object" ? Object.fromEntries(Object.keys(v).sort().map((q) => [q, shape(v[q], q, inVol || VOL.has(q))])) : typeof v === "number" && (inVol || ["poseAgeMs", "levelDb"].includes(k)) ? "num" : typeof v === "number" ? +v.toFixed(9) : v;
async function pair(tag, L, F, port, opts = {}) {
  const env = { ...process.env, SS_PORT: String(port), SS_TYPE: `_ss${port}._tcp`, SS_LOG: `${process.cwd()}/log-${tag}.txt` }; writeFileSync(env.SS_LOG, "");
  const names = [`e2e-${tag}-L`, `e2e-${tag}-F`]; copyFileSync(`bin/ss${L}`, `bin/${names[0]}`); copyFileSync(`bin/ss${F}`, `bin/${names[1]}`);
  for (const n of names) try { execFileSync("defaults", ["delete", n], { stdio: "ignore" }); } catch {}
  const start = (n, args) => { const p = spawn(`bin/${n}`, args, { env }); p.out = ""; p.stdout.on("data", (d) => (p.out += d)); p.stderr.on("data", (d) => (p.out += d)); kids.add(p); return p; };
  const lead = () => start(names[0], ["--role", "leader", "--source", "tone", "--volume", "0", "--web-root", web]);
  const T = []; const sorted = (v) => Array.isArray(v) ? v.map(sorted) : v && typeof v === "object" ? Object.fromEntries(Object.keys(v).sort().map((q) => [q, sorted(v[q])])) : v; const say = (k, v) => T.push(`${k}: ${typeof v === "string" ? v : JSON.stringify(sorted(v))}`); const checks = [];
  const get = (p) => new Promise((ok) => http.get({ host: "127.0.0.1", port, path: p }, (r) => { let b = ""; r.on("data", (d) => (b += d)); r.on("end", () => ok({ s: r.statusCode, t: r.headers["content-type"], c: r.headers["cache-control"], b })); }).on("error", (e) => ok({ s: e.code })));
  const state = async () => JSON.parse((await get("/api/state")).b); const shaped = async (k) => say(k, shape(await state()));
  let leader = lead(); await sleep(1500); await shaped("alone");
  const ws = (p) => new Promise((ok, no) => { const s = new WebSocket(`ws://[::1]:${port}${p}`); s.log = []; s.onmessage = (e) => s.log.push(JSON.parse(e.data)); s.onopen = () => ok(s); s.onerror = no; });
  const ui = await ws("/ws/ui"); const cmd = async (c, ms = 120) => { const n = ui.log.length; ui.send(typeof c === "string" ? c : JSON.stringify(c)); await sleep(ms); return ui.log.slice(n).filter((m) => m.reply); };
  await cmd({ cmd: "calibrateSync" }, 300); say("calibrate alone", (await state()).calibration);
  const follower = start(names[1], ["--role", "follower", ...(opts.host ? ["--leader-host", opts.host] : [])]);
  for (let i = 0; i < 40 && !((await state()).nodes[1]?.playout.locked && (await state()).nodes[1]?.clock.samples > 3); i++) await sleep(250);
  await sleep(2500); await shaped("paired"); let s = await state();
  checks.push(["both locked", s.nodes.length === 2 && s.nodes.every((n) => n.playout.locked)], ["in step", s.nodes.every((n) => Math.abs(n.playout.errorMs) < 1), s.nodes.map((n) => n.playout.errorMs.toFixed(3)).join("/")], ["clock", Math.abs(s.nodes[1].clock.offsetMs) < 0.5, s.nodes[1].clock.offsetMs.toFixed(4) + "ms"], ["buffer", s.nodes.every((n) => n.playout.bufferMs > 150), s.nodes.map((n) => n.playout.bufferMs.toFixed(0)).join("/")]);
  for (const c of [{ cmd: "music", action: "playpause" }, { cmd: "music", action: "play" }, { cmd: "music", action: "pause" }, { cmd: "music", action: "next" }, { cmd: "music", action: "previous" }, { cmd: "music", action: "volume", value: 141.7 }, { cmd: "music", action: "volume", value: -4 }, { cmd: "music", action: "volume" }, { cmd: "music", action: "bogus" }, { cmd: "music" }, { cmd: "playlists" }, { cmd: "search", text: 'say "hi" \\ there' }, { cmd: "search", text: "" }, { cmd: "search" }, { cmd: "playPlaylist", text: 'My "Mix" \\1' }, { cmd: "playPlaylist", text: "Boom" }, { cmd: "playPlaylist" }, { cmd: "playTrack", text: 'AB12"; evil' }, { cmd: "playTrack" }, { cmd: "nope" }, "not json", '{"x":1}', { cmd: "spatialMode", text: "bogus" }, { cmd: "spatialMode" }, { cmd: "playoutLatency" }, { cmd: "masterVolume" }]) say("cmd " + JSON.stringify(c), await cmd(c));
  for (const c of [{ cmd: "spatialMode", text: "off" }, { cmd: "playoutLatency", value: 5000 }, { cmd: "playoutLatency", value: 5 }, { cmd: "playoutLatency", value: 250 }, { cmd: "masterVolume", value: -3 }, { cmd: "resetTrim" }]) { await cmd(c); s = shape(await state()); say("set " + JSON.stringify(c), [s.spatialMode, s.playoutLatencyMs, s.masterVolume, s.calibration, s.nodes.map((n) => n.target)]); }
  const ph = await ws("/ws/phone"); const tell = async (k, m, ms = 200) => { ph.send(JSON.stringify(m)); await sleep(ms); s = shape(await state()); say("phone " + k, [s.room, s.spatialMode, s.nodes.map((n) => n.target)]); };
  await sleep(150); await tell("sweet", { spatialMode: { _0: "sweetSpot" } });
  await tell("a", { anchor: { _0: { speaker: "A", position: [-1, 0.8, 0] } } }); await tell("b", { anchor: { _0: { speaker: "B", position: [1, 0.8, 0.2] } } });
  await tell("pose", { pose: { _0: { position: [0.4, 1.2, 2], forward: [0, -1], tracking: "normal" } } }); await tell("lock", { lock: { _0: true } }); await tell("ignored pose", { pose: { _0: { position: [9, 9, 9], tracking: "limited" } } });
  await tell("unlock", { lock: { _0: false } }); await tell("bad pose", { pose: { _0: { position: [9, 9], tracking: "limited" } } }); await tell("behind", { pose: { _0: { position: [0.4, 1.2, 2], forward: [0, 1], tracking: "limited" } } });
  checks.push(["phone gets state", ph.log.length > 2 && !!ph.log[0].state, ph.log.length], ["ui pushes", ui.log.length > 20, ui.log.length]);
  say("persisted", execFileSync("defaults", ["read", names[0]]).toString()); await tell("reset", { resetRoom: {} }); ph.close(); await sleep(200); say("phone gone", (await state()).room.tracking);
  for (const p of ["/", "/index.html", "/assets/a.js", "/assets/a.css", "/nope"]) say("GET " + p, await get(p));
  const h = await get("/api/state"); say("state headers", [h.s, h.t, h.c]);
  await cmd({ cmd: "calibrateSync" }, 100); say("calibrating", (await state()).calibration); for (let i = 0; i < 40 && (await state()).calibration.status === "running"; i++) await sleep(200);
  await sleep(700); s = await state(); say("calibrated", shape({ ...s.calibration, residualMs: 1, baselineMeters: 1 })); checks.push(["calibration result", Math.abs(s.calibration.residualMs - 0.5) < 0.05 && s.calibration.baselineMeters < 0.05, JSON.stringify(s.calibration)], ["trim reached follower", Math.abs(s.nodes[1].playout.trimMs - 0.5) < 0.05, s.nodes[1].playout.trimMs]);
  if (opts.restart) { leader.kill("SIGKILL"); await sleep(1200); say("follower after leader died", follower.out.trim().split("\n").pop().split(" | ")[0]); leader = lead(); await sleep(6500); s = await state(); checks.push(["reconnected", s.nodes.length === 2 && s.nodes.every((n) => n.playout.locked) && Math.abs(s.nodes[1].playout.errorMs) < 1, s.nodes[1]?.playout.errorMs]); }
  // The status is printed every 2 s, so which moments it catches is chance: only its format is compared here. The calibration result is compared above.
  const norm = (o) => [...new Set(o.trim().split("\n").map((l) => l.replace(/Output: [^·]*/, "Output: X ").replace(/http:\/\/[^:]+/, "http://X").replace(/Follower (Follower|Mac):/, "Follower X:").replace(/ \| Calibration: .*/, "").replace(/-?\d+(\.\d+)?/g, (m) => "#" + (m.split(".")[1]?.length ?? ""))))].sort();
  say("leader terminal", norm(leader.out)); say("follower terminal", norm(follower.out).map((l) => l.replace("waiting", "locked"))); say("scripts", readFileSync(env.SS_LOG, "utf8"));
  leader.kill(); follower.kill(); await sleep(300); for (const n of names) try { execFileSync("defaults", ["delete", n], { stdio: "ignore" }); } catch {}
  writeFileSync(`t-${tag}.txt`, T.join("\n") + "\n"); return { tag, checks };
}
const jobs = [["oldold", "old", "old", 18100, {}], ["newnew", "new", "new", 18110, {}], ["oldnew", "old", "new", 18120, {}], ["newold", "new", "old", 18130, {}], ["oldfix", "old", "old", 18140, { host: "localhost", restart: true }], ["newfix", "new", "new", 18150, { host: "localhost", restart: true }]];
const res = await Promise.all(jobs.map((j) => pair(...j).catch((e) => ({ tag: j[0], checks: [["ran", false, e?.stack ?? String(e)]] }))));
for (const r of res) console.log(r.tag, r.checks.map(([n, ok, v]) => `${ok ? "ok" : "FAIL"} ${n}${v !== undefined ? ` (${v})` : ""}`).join(" · "));
const { spawnSync } = await import("node:child_process"); for (const [a, b] of [["oldold", "newnew"], ["oldold", "oldnew"], ["oldold", "newold"], ["oldfix", "newfix"]]) { const d = spawnSync("diff", [`t-${a}.txt`, `t-${b}.txt`]).stdout.toString().trim(); console.log(`${a} against ${b}: ${readFileSync(`t-${a}.txt`, "utf8").trim().split("\n").length} lines, ${d ? "different:\n" + d.slice(0, 1500) : "identical"}`); }
process.exit(res.every((r) => r.checks.every((c) => c[1])) ? 0 : 1);
