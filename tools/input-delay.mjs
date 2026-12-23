// A console on a (pretend) HDMI capture card: picked in the remote, played by every speaker, with the shortest delay the speakers allow.
import { cluster, sleep, bursts, report } from "./lib.mjs"; import { writeFileSync, rmSync } from "node:fs"; import { execFileSync } from "node:child_process";
const PORT = Number(process.argv[2] ?? 18300), c = cluster(PORT), R = [], NAME = "Test HDMI Capture", file = `${import.meta.dirname}/dump/input-${PORT}`; const plug = (rate = 48000, ch = 2) => writeFileSync(file, `${rate} ${ch}`), unplug = () => rmSync(file, { force: true }); const env = { SS_INPUT: file };
const up = () => Number(execFileSync("python3", ["-c", "import time;print(time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)/1e6)"]).toString());
/** ms from a burst entering the input to it leaving each speaker (the device's own output latency included). Bursts enter centred 10 ms after every half second. */
const delays = (p, lat, since) => bursts(p.dump, since).flatMap((e) => e.sides.flatMap((side, i) => side.slice(1, -1).map((x) => { const t = x.t + lat - 10; return { ms: ((t % 500) + 500) % 500, at: t, side: i }; })));
const stat = (d) => { const v = d.map((x) => x.ms), m = v.reduce((a, b) => a + b, 0) / v.length; return { n: v.length, mean: m, min: Math.min(...v), max: Math.max(...v) }; }; const lat = (s, id) => s.speakers.find((x) => x.id === id).playout.outputLatencyMs; const show = (x) => `${x.mean.toFixed(1)} ms, ${x.min.toFixed(1)} to ${x.max.toFixed(1)}, ${x.n} bursts`;
const drops = (s) => s.speakers.map((x) => [x.playout.underruns, x.playout.resyncs]);
const measure = async (procs, sec = 10) => { await sleep(2500); const a = await c.state(), t = up(); await sleep(sec * 1000); const b = await c.state(); return { s: b, d: procs.map((p, i) => stat(delays(p, lat(b, "ABC"[i]), t))), lost: drops(b).map((x, i) => [x[0] - drops(a)[i][0], x[1] - drops(a)[i][1]]) }; };
const ready = (n) => (s) => s.speakers.length === n && s.speakers.every((x) => x.playout.locked) && s.capture.active;

unplug(); const typo = c.leader(["--source", "nope"], env); await sleep(1500); R.push(["an unknown input stops with a message", typo.exitCode === 1 && /no sound input called nope/.test(typo.out), typo.out.trim()]);
plug(); let L = c.leader(["--source", NAME], env); let s = await c.until(ready(1)); R.push(["plays the input", s.input?.name === NAME && s.capture.active && s.capture.sampleRate === 48000 && s.inputs.length === 1, `${s.input?.name}, ${s.capture.sampleRate} Hz, ${s.capture.levelDb.toFixed(0)} dB`]);
let m = await measure([L]); const alone = m; R.push(["one Mac: as short as its speakers allow", m.d[0].n > 10 && m.s.effectiveLatencyMs <= 80 && Math.abs(m.d[0].mean - m.s.effectiveLatencyMs) < 1 && m.d[0].max - m.d[0].min < 1, `set to ${m.s.effectiveLatencyMs} ms, measured ${show(m.d[0])}`]);
R.push(["one Mac: no dropouts in 10 s", m.lost.every(([u, r]) => u === 0 && r === 0), m.lost]);
const F = c.follower(1); s = await c.until(ready(2)); m = await measure([L, F], 20); const two = m; R.push(["two Macs: still short", m.s.effectiveLatencyMs <= 130 && m.d.every((d) => d.n > 5 && Math.abs(d.mean - m.s.effectiveLatencyMs) < 1), `set to ${m.s.effectiveLatencyMs} ms, measured A ${show(m.d[0])}; B ${show(m.d[1])}`]);
R.push(["two Macs: in step", Math.abs(m.d[0].mean - m.d[1].mean) < 0.5, `${Math.abs(m.d[0].mean - m.d[1].mean).toFixed(3)} ms apart`]); R.push(["two Macs: no dropouts in 20 s", m.lost.every(([u, r]) => u === 0 && r === 0), m.lost]);
const bad = report(R); await c.stop(); unplug(); process.exit(bad ? 1 : 0);
