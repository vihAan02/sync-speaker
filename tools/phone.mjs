// The iPhone app (simulator, silenced) as a speaker next to a Mac. Needs iphone/speaker.sh first.
import { cluster, sleep, bursts, report, OUT } from "./lib.mjs"; import { execFileSync } from "node:child_process"; import { rmSync } from "node:fs";
const U = process.env.SIMULATOR ?? "booted", B = "dev.syncspeaker.harness.spk", port = 18230, c = cluster(port), R = [], dump = import.meta.dirname + "/dump/phone"; rmSync(dump, { force: true });
const sim = (...a) => execFileSync("xcrun", ["simctl", ...a], { env: { ...process.env, SIMCTL_CHILD_SS_PORT: String(port), SIMCTL_CHILD_SS_TYPE: `_ss${port}._tcp`, SIMCTL_CHILD_SS_DUMP: dump } }).toString();
const L = c.leader(["--source", "tone"]); sim("install", U, "iphone/dd-spk/Build/Products/Debug-iphonesimulator/SyncSpeakerPhone.app"); await c.until((s) => s.speakers.length === 1);
sim("launch", "--terminate-running-process", U, B); let s = await c.until((s) => s.speakers.length === 2 && s.speakers.every((x) => x.playout.locked), 25000); const by = (id) => s.speakers.find((x) => x.id === id);
R.push(["joined", by("B")?.kind === "phone", s.speakers.map((x) => `${x.id}:${x.name}:${x.device}:${x.kind}:${x.target.role}`).join(" ")]);
await sleep(7000); s = await c.state(); R.push(["in step", Math.abs(by("B").playout.errorMs) < 0.5 && by("B").playout.locked, [by("B").playout.errorMs, by("B").clock.jitterMs, by("B").playout.outputLatencyMs, by("B").playout.bufferMs]]);
const cl = Number(execFileSync("python3", ["-c", "import time;print(time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)/1e6)"]).toString());
const mac = bursts(L.dump, cl - 4000)[0].sides, ph = bursts(dump, cl - 4000).at(-1).sides; const la = by("A").playout.outputLatencyMs, lb = by("B").playout.outputLatencyMs;
const d = ph[0].slice(1, -1).map((x) => ((x.t + lb - (mac[0][1].t + la)) % 1000 + 1000) % 1000 - 500); R.push(["right channel on the phone, lined up with the Mac's left", ph[0].length > 2 && d.every((x) => Math.abs(x) < 0.5), d.map((x) => x.toFixed(3))]);
const u = by("B").playout.underruns; await sleep(3000); s = await c.state(); R.push(["no dropouts", by("B").playout.underruns === u, u]);
const ui = await c.ws("/ws/ui"); ui.send(JSON.stringify({ cmd: "speakerRole", speaker: "B", text: "effects" })); s = await c.until((s) => s.speakers[1].target.role === "effects"); R.push(["role change", by("A").target.role === "stereo", s.speakers.map((x) => x.target.role)]); await sleep(900);
sim("io", U, "screenshot", OUT + "/iphone-speaker.png"); sim("terminate", U, B); s = await c.until((s) => s.speakers.length === 1, 8000); R.push(["leaves when closed", s.speakers.length === 1 && s.speakers[0].target.role === "stereo"]);
report(R); await c.stop(); process.exit(0);
