// Dropouts over two equal stretches: leaving map mode alone, and switching it every half second.
import { cluster, sleep, report } from "./lib.mjs"; const c = cluster(18265), R = [];
c.leader(["--source", "tone"]); await c.until((s) => s.speakers.length === 1); c.follower("1"); c.follower("2");
await c.until((s) => s.speakers.length === 3 && s.speakers.every((x) => x.playout.locked), 20000); await sleep(3000);
const count = async () => (await c.state()).speakers.map((x) => x.playout.underruns + x.playout.resyncs), p = await c.ws("/ws/phone"); const quiet = [], busy = [];
for (let round = 0; round < 2; round++) { let a = await count(); await sleep(6000); let b = await count(); quiet.push(b.map((x, i) => x - a[i])); a = await count(); for (let i = 0; i < 12; i++) { p.send(JSON.stringify({ mapMode: { _0: i % 2 === 0 } })); await sleep(500); } b = await count(); busy.push(b.map((x, i) => x - a[i])); }
const s = await c.state(); R.push(["no extra dropouts while switching", busy.flat().reduce((a, b) => a + b, 0) <= quiet.flat().reduce((a, b) => a + b, 0), { quiet, busy }], ["still locked", s.speakers.every((x) => x.playout.locked), s.speakers.map((x) => x.playout.errorMs.toFixed(3))]);
report(R); await c.stop(); process.exit(0);
