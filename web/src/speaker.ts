// The page that turns this device into a speaker (speaker.html).
import { chirp, ClusterClock, OutputClock, Renderer, Stream, type Render } from "./player";
import { roleNames } from "./roles";

/** Mirrors OutputPlan in Sources/SyncSpeaker/Protocol/Speakers.swift. */
interface Plan {
  render: Render;
  volume: number;
  trimSeconds: number;
  letter?: string;
  mapMode?: boolean;
}

type Incoming =
  | { pong: { t1: number; t2: number; t3: number } }
  | { play: { _0: Plan } }
  | { chirp: { _0: { up: boolean; startClusterNs: number } } };

/** Frames per scheduled block, and how far ahead blocks are scheduled at least and at most. */
const BLOCK = 2048;
const LEAD_SECONDS = 0.04;
const AHEAD_SECONDS = 0.5;

const element = <T extends HTMLElement>(id: string) => document.getElementById(id) as T;
const now = () => performance.now() * 1e6;

function deviceKind(): "tv" | "tablet" | "phone" | "computer" {
  const agent = navigator.userAgent;
  if (/TV|Tizen|Web0S|webOS|BRAVIA|AFT|CrKey|Xbox|PlayStation/i.test(agent)) return "tv";
  if (/iPad/.test(agent) || (/Mac/.test(agent) && navigator.maxTouchPoints > 1) || (/Android/.test(agent) && !/Mobile/.test(agent))) return "tablet";
  return /iPhone|Android|Mobile/.test(agent) ? "phone" : "computer";
}

function deviceName() {
  const agent = navigator.userAgent;
  const known = ["iPhone", "iPad", "Xbox", "PlayStation"].find((name) => agent.includes(name));
  return known ?? { tv: "TV", tablet: "Tablet", phone: "Phone", computer: "Computer" }[deviceKind()];
}

/** Storage is blocked in some private windows and TV browsers; the page works without it. */
const memory = {
  get: (key: string) => { try { return localStorage.getItem(key); } catch { return null; } },
  set: (key: string, value: string) => { try { localStorage.setItem(key, value); } catch { /* not remembered */ } },
};

function deviceID() {
  const saved = memory.get("speaker.id");
  if (saved) return saved;
  // crypto.randomUUID needs HTTPS.
  const id = Array.from(crypto.getRandomValues(new Uint8Array(12)), (byte) => byte.toString(16).padStart(2, "0")).join("");
  memory.set("speaker.id", id);
  return id;
}

class Speaker {
  private context = new AudioContext({ latencyHint: "playback", sampleRate: 48_000 });
  private stream = new Stream();
  private renderer = new Renderer();
  private cluster = new ClusterClock();
  private output = new OutputClock(this.context);
  private plan?: Plan;
  /** Context frame up to which audio is scheduled. */
  private scheduled = 0;
  private scheduledSources = new Set<AudioBufferSourceNode>();
  private socket?: WebSocket;
  private timers: ReturnType<typeof setInterval>[] = [];
  private stopped = false;
  private wakeLock?: { release(): Promise<void> };

  constructor(private name: string, private onStatus: (status: string, detail: string, letter?: string) => void,
              private onMapMode: (letter?: string, lost?: boolean) => void) {
    // iPhones treat this as music: it plays with the ring switch off.
    const session = (navigator as { audioSession?: { type: string } }).audioSession;
    if (session) session.type = "playback";
    void this.context.resume();
    void this.keepAwake();
    document.addEventListener("visibilitychange", this.wake);
    this.connect();
    this.timers = [
      setInterval(() => this.ping(), 250),
      setInterval(() => this.pump(), 100),
      setInterval(() => this.report(), 1000),
    ];
  }

  stop() {
    this.stopped = true;
    this.timers.forEach(clearInterval);
    document.removeEventListener("visibilitychange", this.wake);
    this.socket?.close();
    this.onMapMode();
    void this.wakeLock?.release();
    void this.context.close();
  }

  private wake = () => {
    if (document.visibilityState !== "visible") return;
    void this.context.resume();
    void this.keepAwake();
  };

  /** Only offered on secure pages; elsewhere the user has to keep the screen on. */
  private async keepAwake() {
    try {
      this.wakeLock = await navigator.wakeLock?.request("screen");
    } catch { /* not allowed right now */ }
  }

  private connect() {
    const socket = new WebSocket(`${location.protocol === "https:" ? "wss" : "ws"}://${location.host}/ws/speaker`);
    socket.binaryType = "arraybuffer";
    this.socket = socket;
    this.cluster = new ClusterClock();
    socket.onopen = () => {
      this.send({ hello: { _0: { nodeID: deviceID(), name: this.name, kind: deviceKind(), version: 2 } } });
      // Several quick exchanges, so that it can start playing right away.
      for (let i = 0; i < 6; i++) setTimeout(() => this.ping(), i * 40);
    };
    socket.onmessage = ({ data }) => {
      if (typeof data === "string") this.receive(JSON.parse(data) as Incoming);
      else if (this.stream.push(data as ArrayBuffer)) this.pump();
    };
    socket.onclose = () => {
      this.plan = undefined;
      this.onMapMode(undefined, true);
      this.renderer.locked = false;
      if (!this.stopped) setTimeout(() => !this.stopped && this.connect(), 1500);
    };
  }

  private send(message: object) {
    if (this.socket?.readyState === WebSocket.OPEN) this.socket.send(JSON.stringify(message));
  }

  private ping() {
    this.send({ ping: { t1: now() } });
  }

  private receive(message: Incoming) {
    if ("pong" in message) {
      const { t1, t2, t3 } = message.pong;
      this.cluster.add(t1, t2, t3, now());
    } else if ("play" in message) {
      this.plan = message.play._0;
      this.renderer.render = this.plan.render;
      this.renderer.volume = this.plan.volume;
      this.onMapMode(this.plan.mapMode ? this.plan.letter : undefined);
    } else if ("chirp" in message) {
      const { up, startClusterNs } = message.chirp._0;
      const samples = chirp(up, this.context.sampleRate);
      const heard = startClusterNs - this.cluster.offset - (this.plan?.trimSeconds ?? 0) * 1e9;
      this.schedule([samples, samples], this.output.contextTime(heard));
    }
  }

  private schedule(channels: Float32Array[], at: number) {
    const buffer = this.context.createBuffer(2, channels[0].length, this.context.sampleRate);
    channels.forEach((data, channel) => buffer.getChannelData(channel).set(data));
    const source = this.context.createBufferSource();
    source.buffer = buffer;
    source.connect(this.context.destination);
    source.onended = () => this.scheduledSources.delete(source);
    this.scheduledSources.add(source); // keeps it alive until it has played
    source.start(Math.max(0, at));
  }

  /** Schedules every block whose audio has arrived. Runs whenever audio arrives, which also works in a background tab. */
  private pump() {
    const { context, stream, renderer, cluster, plan } = this;
    if (context.state !== "running") return;
    this.output.update();
    if (!plan || !stream.npf || cluster.count < 4) return;

    const rate = context.sampleRate;
    for (;;) {
      const current = context.currentTime * rate;
      if (this.scheduled < current + LEAD_SECONDS * rate * 0.5) this.scheduled = Math.ceil(current + LEAD_SECONDS * rate);
      if (this.scheduled > current + AHEAD_SECONDS * rate) return;
      const heard = this.output.heardAt(this.scheduled / rate) + cluster.offset + plan.trimSeconds * 1e9;
      // Wait for the audio while there is time.
      if (!renderer.isReady(stream, heard, BLOCK, 1e9 / rate) && this.scheduled > current + LEAD_SECONDS * rate) return;
      const left = new Float32Array(BLOCK);
      const right = new Float32Array(BLOCK);
      renderer.process(stream, heard, 1e9 / rate, left, right);
      this.schedule([left, right], this.scheduled / rate);
      this.scheduled += BLOCK;
    }
  }

  private report() {
    const { context, renderer, cluster, stream } = this;
    const heard = this.output.heardAt(context.currentTime) + cluster.offset;
    const latencyMs = ((context.outputLatency || 0) + (context.baseLatency || 0)) * 1000;
    const connected = this.socket?.readyState === WebSocket.OPEN;
    this.send({
      status: {
        clock: { offsetMs: cluster.offset / 1e6, jitterMs: cluster.jitterMs, rttMs: cluster.tripMs, skewPpm: 0, samples: cluster.count },
        playout: {
          locked: renderer.locked && context.state === "running", errorMs: renderer.errorMs, ratioPpm: renderer.ratioPpm,
          bufferMs: stream.npf ? ((stream.end - Renderer.target(stream, heard)) / stream.rate) * 1000 : 0,
          delayMs: renderer.render.delaySeconds * 1000, gain: renderer.render.gain, peakDb: -120, underruns: renderer.underruns,
          resyncs: renderer.resyncs, outputLatencyMs: latencyMs, trimMs: (this.plan?.trimSeconds ?? 0) * 1000,
        },
      },
    });
    if (context.state !== "running") this.onStatus("Paused by this device. Tap Stop, then Start.", "");
    else if (!connected) this.onStatus("Can’t reach the Mac. Retrying…", "");
    else if (!renderer.locked) this.onStatus("Getting in step…", "");
    else {
      this.onStatus(`Playing: ${roleNames[renderer.render.role]}`,
        "Keep this page open and the screen on. Choose what it plays in the remote.", this.plan?.letter);
    }
  }
}

const app = element("app");
const name = element<HTMLInputElement>("name");
const toggle = element<HTMLButtonElement>("toggle");
const map = element<HTMLButtonElement>("map");
let speaker: Speaker | undefined;
/** The speaker whose map mode code is wanted. It stays wanted after closing the code by hand. */
let mapped: string | undefined;
/** Closed by hand, until map mode ends. */
let closed = false;

/** Squares per side of the code (MapMarker.modules), and the empty border it needs. */
const CODE = 21;
const BORDER = 4;

/** Fits the code to the screen, with every square a whole number of pixels so that its edges stay sharp. */
function sizeCode() {
  const pixels = window.devicePixelRatio || 1;
  const square = Math.floor((Math.min(window.innerWidth, window.innerHeight) * pixels) / (CODE + 2 * BORDER)) / pixels;
  const code = element("map-code");
  code.style.width = code.style.height = `${square * CODE}px`;
}

/** `lost` says that only the connection ended, and not map mode. */
function showCode(letter?: string, lost = false) {
  if (!letter && !lost) closed = false;
  if (letter === mapped) return;
  mapped = letter;
  if (letter) {
    element<HTMLImageElement>("map-code").src = `/api/map/${letter}`;
    element("map-letter").textContent = letter;
    map.setAttribute("aria-label", `Map mode code of speaker ${letter}. Press to close.`);
    sizeCode();
  }
  const shown = letter !== undefined && !closed;
  document.body.classList.toggle("mapping", shown);
  // Lets a TV remote's OK button close it.
  (shown ? map : toggle).focus();
}

map.onclick = () => {
  closed = true;
  document.body.classList.remove("mapping");
  toggle.focus();
};
window.addEventListener("resize", sizeCode);

name.value = memory.get("speaker.name") ?? deviceName();

toggle.onclick = () => {
  if (speaker) {
    speaker.stop();
    speaker = undefined;
    app.classList.remove("on", "has-letter");
    toggle.classList.remove("stop");
    toggle.textContent = "Start";
    element("title").textContent = "Use this device as a speaker";
    element("status").textContent = "It plays in step with your Mac and the other speakers.";
    element("detail").textContent = "";
    return;
  }
  const chosen = name.value.trim() || deviceName();
  memory.set("speaker.name", chosen);
  app.classList.add("on");
  toggle.classList.add("stop");
  toggle.textContent = "Stop";
  element("title").textContent = chosen;
  element("status").textContent = "Connecting…";
  element("letter").textContent = "";
  speaker = new Speaker(chosen, (status, detail, letter) => {
    element("status").textContent = status;
    element("detail").textContent = detail;
    if (letter) {
      element("letter").textContent = letter;
      app.classList.add("has-letter");
    }
  }, showCode);
};
