// 7 Macs, true 7.1 test signal: every Mac plays its own channel, all on the same timeline; then roles, levels, removal and memory.
import { cluster, sleep, bursts, report } from "./lib.mjs"; import { execFileSync } from "node:child_process";
const c = cluster(18200), R = []; const L = c.leader(["--source", "tone71"]); await sleep(1200);
const F = []; for (let i = 1; i <= 6; i++) { F.push(c.follower(i)); await sleep(350); }
let s = await c.until((s) => s.speakers.length === 7 && s.speakers.every((x) => x.playout.locked && x.clock.samples > 5 || x.id === "A"), 20000);
R.push(["7 Macs joined", s.speakers.length === 7, s.speakers.map((x) => x.id + ":" + x.target.role).join(" ")]);
R.push(["in step", s.speakers.every((x) => Math.abs(x.playout.errorMs) < 0.5), s.speakers.map((x) => x.playout.errorMs.toFixed(3)).join("/")]);
await sleep(9000); s = await c.state();
R.push(["no dropouts", s.speakers.every((x) => x.playout.underruns < 40 && x.playout.resyncs <= 1), s.speakers.map((x) => x.playout.underruns + "/" + x.playout.resyncs).join(" ")]);
const up = Number(execFileSync("python3", ["-c", "import time;print(time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)/1e6)"]).toString());
const heard = [L, ...F].map((p) => bursts(p.dump, up - 9000)[0].sides[0]);
const want = { left: 0, right: 1, center: 2, sideLeft: 4, sideRight: 5, backLeft: 6, backRight: 7 };
const order = s.speakers.map((x) => x.target.role); const t0 = heard[0].reduce((a, b) => (b.peak > a.peak * 1.2 ? b : a)); // A plays channel 0 (and channel 3 more quietly)
const own = heard.map((h, i) => h.filter((x) => { const ch = Math.round((x.t - t0.t) / 500); return ((ch % 8) + 8) % 8 === want[order[i]]; }));
R.push(["each Mac plays only its own channel (front pair also LFE)", heard.every((h, i) => h.every((x) => { const ch = ((Math.round((x.t - t0.t) / 500) % 8) + 8) % 8; return ch === want[order[i]] || (ch === 3 && i < 2); }) && own[i].length >= 1), heard.map((h) => h.length).join("/")]);
const off = own.map((h) => { const d = (h[0].t - t0.t) / 500; return (d - Math.round(d)) * 500; }); R.push(["speakers within 0.3 ms of each other", off.every((x) => Math.abs(x) < 0.3), off.map((x) => x.toFixed(3)).join(" ")]);
R.push(["same loudness", own.every((h) => Math.abs(h[0].peak / own[0][0].peak - 1) < 0.02), own.map((h) => h[0].peak.toFixed(3)).join(" ")]);
const ui = await c.ws("/ws/ui"); const cmd = async (m, ms = 400) => { ui.send(JSON.stringify(m)); await sleep(ms); return c.state(); }; const by = (s, id) => s.speakers.find((x) => x.id === id);
s = await cmd({ cmd: "speakerRole", speaker: "D", text: "subwoofer" }); R.push(["role picked", by(s, "D").target.role === "subwoofer" && by(s, "D").chosenRole === "subwoofer" && by(s, "D").target.highHz === 120, s.speakers.map((x) => x.id + ":" + x.target.role).join(" ")]);
s = await cmd({ cmd: "speakerRole", speaker: "D", text: "band" }); s = await cmd({ cmd: "speakerBand", speaker: "D", band: [800, 2000] }); R.push(["band", by(s, "D").target.lowHz === 800 && by(s, "D").target.highHz === 2000]);
s = await cmd({ cmd: "speakerBand", speaker: "D", band: [2000, 800] }); R.push(["bad band refused", by(s, "D").target.lowHz === 800]);
s = await cmd({ cmd: "speakerLevel", speaker: "C", value: 0.5 }, 900); s = await cmd({ cmd: "speakerTrim", speaker: "C", value: 12 }, 900); R.push(["level and timing", by(s, "C").level === 0.5 && by(s, "C").playout.trimMs === 12, by(s, "C").playout.trimMs]);
s = await cmd({ cmd: "speakerRole", speaker: "D" }); R.push(["back to automatic", !by(s, "D").chosenRole && by(s, "D").target.role === "sideLeft"]);
s = await cmd({ cmd: "removeSpeaker", speaker: "C" }); R.push(["a Mac's main speaker stays", s.speakers.length === 7]);
F[2].kill(); s = await c.until((s) => s.speakers.length === 6, 5000); R.push(["one leaves, the rest regroup", s.speakers.length === 6 && !by(s, "D"), s.speakers.map((x) => x.id + ":" + x.target.role).join(" ")]);
ui.send(JSON.stringify({ cmd: "identify", speaker: "B" })); await sleep(300); R.push(["no error from identify", !ui.log.some((m) => m.reply?.error), ui.log.filter((m) => m.reply)]);
const D = c.follower(3); s = await c.until((s) => s.speakers.length === 7, 8000); s = await c.state(); R.push(["it comes back as D", !!by(s, "D"), s.speakers.map((x) => x.id).join("")]);
L.kill(); await sleep(1000); const L2 = c.leader(["--source", "tone71"]); s = await c.until((s) => s.speakers.length === 7 && by(s, "C")?.playout.locked, 12000); R.push(["leader restarts: everyone returns with their settings", s.speakers.length === 7 && by(s, "C").level === 0.5 && Math.abs(by(s, "C").trimMs - 12) < 1e-6, s.speakers.map((x) => x.id).join("")]);
console.log(L2.out.trim().split("\n").pop().replaceAll(" | ", "\n   ")); console.log(D.out.trim().split("\n").pop().replaceAll(" | ", "\n   "));
report(R); console.log(heard.map((h) => h.map((x) => ((x.t - t0.t) / 500).toFixed(2) + "@" + x.peak.toFixed(2)).join(" ")).join("\n")); await c.stop(); process.exit(0);
