// Map mode on a leader with two follower Macs: on and off by the iPhone, the menu's path through the same state, reconnects.
import { cluster, sleep, report } from "./lib.mjs"; const c = cluster(18260), R = [], targets = (p) => [...p.out.matchAll(/TARGET (\w+)/g)].map((m) => m[1]);
const L = c.leader(["--source", "tone"]); await c.until((s) => s.speakers.length === 1); const A = c.follower("1"); await c.until((s) => s.speakers.length === 2); const B = c.follower("2");
let s = await c.until((s) => s.speakers.length === 3 && s.speakers.every((x) => x.playout.locked), 20000); R.push(["three Macs", s.speakers.length === 3 && s.mapMode === false, s.speakers.map((x) => x.id + ":" + x.kind)]);
const under = (s) => s.speakers.map((x) => [x.playout.underruns, x.playout.resyncs]); await sleep(1500); const before = under(await c.state());
const say = (w, m) => w.send(JSON.stringify(m)); let p = await c.ws("/ws/phone"); say(p, { mapMode: { _0: true } }); s = await c.until((s) => s.mapMode, 3000); await sleep(1200);
R.push(["each Mac shows its own letter", s.mapMode === true && [L, A, B].map((x) => targets(x).at(-1)).join("") === "ABC", [L, A, B].map(targets)]);
R.push(["the phone is told", p.log.at(-1).state.mapMode === true]);
say(p, { mapMode: { _0: false } }); await sleep(1300); R.push(["off", [L, A, B].every((x) => targets(x).at(-1) === "none"), [L, A, B].map(targets)]);
say(p, { mapMode: { _0: true } }); await sleep(1300); p.close(); await sleep(1300); s = await c.state(); const after = under(s); R.push(["playback untouched by three switches", JSON.stringify(after) === JSON.stringify(before) && s.speakers.every((x) => x.playout.locked), { before, after }]); R.push(["ends when the phone is gone", s.mapMode === false && [L, A, B].every((x) => targets(x).at(-1) === "none")]);
p = await c.ws("/ws/phone"); say(p, { mapMode: { _0: true } }); await sleep(1200); B.kill(); await sleep(2500); const B2 = c.follower("2"); await c.until((s) => s.speakers.filter((x) => x.connected).length === 3, 15000); await sleep(1500); R.push(["a Mac that joins later shows it too", targets(B2).at(-1) === "C", targets(B2)]);
const C2 = c.follower("3"); await c.until((s) => s.speakers.length === 4, 12000); await sleep(1500); R.push(["and a new one", targets(C2).at(-1) === "D", targets(C2)]);
L.kill(); await sleep(6000); R.push(["followers stop when the leader is gone", [A, B2, C2].every((x) => targets(x).at(-1) === "none"), [A, B2, C2].map(targets)]);
report(R); await c.stop(); process.exit(0);
