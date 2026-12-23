// A phone and a TV join through their browsers: timing against the leader's own output, channels, roles, chirps, reconnects.
import { cluster, sleep, bursts, report, OUT } from "./lib.mjs"; import { chrome, RECORD, IPHONE, TV } from "./chrome.mjs"; import { execFileSync } from "node:child_process";
const c = cluster(18220), R = []; let L = c.leader(["--source", "tone"]); const b = await chrome(); await sleep(1500);
const base = "http://127.0.0.1:18220"; const r = await c.get("/speaker"); R.push(["/speaker leads to the page", r.s === 307 && r.h.location === "/speaker.html", [r.s, r.h.location]]);
const qr = await c.get("/api/speaker-qr.png"); R.push(["QR code", qr.h["content-type"] === "image/png" && qr.b.length > 500, qr.b.length]); (await import("node:fs")).writeFileSync(OUT + "/qr.png", qr.b);
const phone = await b.page(base + "/speaker.html", { ua: IPHONE, init: RECORD, touch: true }); const tv = await b.page(base + "/speaker.html", { ua: TV, init: RECORD, width: 1280, height: 720 }); await sleep(600);
R.push(["names guessed", (await phone.js("document.getElementById('name').value")) === "iPhone" && (await tv.js("document.getElementById('name').value")) === "TV"]);
await phone.shot(OUT + "/phone-off.png"); await phone.js("document.getElementById('toggle').click()"); await sleep(700); await tv.js("document.getElementById('toggle').click()");
let s = await c.until((s) => s.speakers.length === 3 && s.speakers.every((x) => x.playout.locked)); await sleep(14500); s = await c.state(); const by = (id) => s.speakers.find((x) => x.id === id);
R.push(["joined with roles", s.speakers.map((x) => x.kind + ":" + x.target.role).join() === "mac:sideLeft,phone:sideRight,tv:stereo", s.speakers.map((x) => `${x.id}:${x.name}:${x.kind}:${x.target.role}`).join(" ")]);
R.push(["in step by their own account", s.speakers.every((x) => Math.abs(x.playout.errorMs) < 1), s.speakers.map((x) => `${x.playout.errorMs.toFixed(3)} ${x.clock.jitterMs.toFixed(2)}`).join(" / ")]);
// Independent check: map each page's audio clock to this Mac's clock over the debugger, and compare burst times with the leader's recording.
const uptimeMinusNode = Number(execFileSync("./clk").toString()); // node's hrtime also counts sleep
const measure = async (page) => { let best = { trip: 1e9 }; for (let i = 0; i < 40; i++) { const a = Number(process.hrtime.bigint()) / 1e6; const p = await page.js("performance.now()"); const z = Number(process.hrtime.bigint()) / 1e6; if (z - a < best.trip) best = { trip: z - a, off: (a + z) / 2 - p }; } const stamps = []; for (let i = 0; i < 25; i++) { stamps.push(await page.js("(() => { const s = __ctx.getOutputTimestamp(); return s.performanceTime - s.contextTime * 1000; })()")); await sleep(20); } stamps.sort((x, y) => x - y); const heard = await page.js("__bursts()"); return heard.map((l) => l.slice(-6).map((x) => ({ t: x.t + stamps[12] + best.off + uptimeMinusNode, peak: x.peak }))); };
const latency = 0; const mine = () => bursts(L.dump)[0].sides[0]; const near = (list, t) => list.reduce((a, x) => (Math.abs(x.t - t) < Math.abs(a - t) ? x.t : a), 1e18) - t;
const m0 = await measure(phone), m1 = await measure(tv); const outLat = by("A").playout.outputLatencyMs; const ref = mine().map((x) => ({ ...x, t: x.t + outLat }));
const mid = (l) => [...l].sort((x, y) => x - y)[l.length >> 1]; 
const dPhone = m0[0].slice(0, -1).map((x) => near(ref, x.t)), dTV = [...m1[0], ...m1[1]].slice(0, -1).map((x) => near(ref, x.t)); // A plays side left: 12 ms late on purpose, like the phone's side right
R.push(["phone lines up with the Mac", Math.abs(mid(dPhone)) < 3, dPhone.map((x) => (-x).toFixed(2)).join(" ")]);
R.push(["TV lines up (front is 12 ms ahead of the sides)", Math.abs(mid(dTV) - 12) < 3, dTV.map((x) => (-x).toFixed(2)).join(" ")]);
R.push(["TV keeps left and right apart", m1[0].length > 3 && m1[1].length > 3 && Math.abs(Math.abs(m1[0][2].t - m1[1][2].t) % 1000 - 500) < 1]);
R.push(["blocks join without gaps", (await phone.js("__gaps()")) === 0 && (await tv.js("__gaps()")) === 0]);
const both = (s) => s.speakers.map((x) => x.playout.underruns + "/" + x.playout.resyncs), u0 = both(s); await sleep(8000); s = await c.state(); R.push(["no underruns or resyncs in 8 s", both(s).join(" ") === u0.join(" "), "since joining: " + both(s).join(" ")]);
await phone.shot(OUT + "/phone-on.png"); await tv.shot(OUT + "/tv-on.png");
const ui = await c.ws("/ws/ui"); const cmd = async (m, ms = 400) => { ui.send(JSON.stringify(m)); await sleep(ms); s = await c.state(); };
await cmd({ cmd: "speakerRole", speaker: "B", text: "band" }); await cmd({ cmd: "speakerBand", speaker: "B", band: [3000, 9000] }, 3500); await phone.js("__played.length = 0"); await sleep(2500); let h = await phone.js("__bursts()"); R.push(["phone plays only its band (1 kHz click is out of range)", h[0].every((x) => x.peak < 0.03), h[0].map((x) => x.peak.toFixed(4))]);
await cmd({ cmd: "speakerBand", speaker: "B", band: [500, 2000] }, 3500); await phone.js("__played.length = 0"); await sleep(2500); h = await phone.js("__bursts()"); R.push(["and in range it is back", h[0].length > 2 && h[0].every((x) => x.peak > 0.2), h[0].map((x) => x.peak.toFixed(3))]);
R.push(["phone shows what it plays", (await phone.js("document.getElementById('status').textContent")).includes("Chosen frequencies") && (await phone.js("document.getElementById('letter').textContent")) === "B"]);
await cmd({ cmd: "masterVolume", value: 0 }, 1500); await phone.js("__played.length = 0"); await sleep(1200); await cmd({ cmd: "identify", speaker: "B" }, 1500); const chirps = await phone.js("__played.filter((b) => Math.abs(b.l.length - 2400) < 2 && Math.max(...b.l) > 0.3).length"); R.push(["identify chirps on the phone", chirps === 1, chirps]); await cmd({ cmd: "masterVolume", value: 1 });
L.kill(); await sleep(2500); R.push(["says so when the Mac is gone", (await phone.js("document.getElementById('status').textContent")).includes("reach"), await phone.js("document.getElementById('status').textContent")]);
L = c.leader(["--source", "tone"]); s = await c.until((s) => s.speakers.length === 3 && s.speakers.every((x) => x.playout.locked), 12000); R.push(["comes back by itself with its role", s.speakers.length === 3 && by("B")?.chosenRole === "band" && by("B").playout.locked, s.speakers.map((x) => x.id + ":" + x.name).join(" ")]);
await phone.js("document.getElementById('toggle').click()"); s = await c.until((s) => s.speakers.length === 2, 4000); R.push(["Stop leaves", s.speakers.length === 2]);
await tv.close(); s = await c.until((s) => s.speakers.length === 1, 6000); R.push(["closing the page leaves", s.speakers.length === 1]);
R.push(["no script errors", b.errors.length === 0, b.errors]); report(R); b.kill(); await c.stop(); process.exit(0);
