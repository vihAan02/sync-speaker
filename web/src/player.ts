import type { Role } from "./roles";

// Plays the leader's stream in step with its clock. The same algorithm as the Macs' renderer (Sources/CDSP/cdsp.c), run in
// blocks a little ahead of time, because a page served over plain HTTP can't have an audio thread of its own (AudioWorklet).

/** Mirrors SpeakerRender in Sources/SyncSpeaker/Protocol/Speakers.swift. */
export interface Render {
  role: Role;
  delaySeconds: number;
  gain: number;
  mix: number[][];
  lowHz?: number;
  highHz?: number;
  punch: number;
}

const MAX_CORRECTION = 200e-6;
const KP = 0.1;
const KI = (KP * KP) / 4;
const RESYNC_SECONDS = 0.005;
const DELAY_SLEW = 0.001;
const GAIN_TAU = 0.03;
const MIX_TAU = 0.15;
const BUTTERWORTH_Q = [0.5411961, 1.30656296];

const clamp = (value: number, limit: number) => Math.max(-limit, Math.min(limit, value));
const pole = (tau: number, rate: number) => 1 - Math.exp(-1 / (tau * rate));

/** The last few seconds of the stream, by absolute frame. */
export class Stream {
  static readonly capacity = 1 << 18;
  rate = 48_000;
  channels: Float32Array[] = [];
  /** Frame `index` is heard at cluster time `pts` (ns), and frames are `npf` ns apart. */
  index = 0;
  pts = 0;
  npf = 0;
  end = 0;
  private epoch = -1;

  /** Reads one chunk (AudioChunkHeader in WireFormat.swift). Returns false if it isn't one. */
  push(buffer: ArrayBuffer): boolean {
    const view = new DataView(buffer);
    if (buffer.byteLength < 40 || view.getUint32(0, true) !== 0x53534155 || view.getUint8(4) !== 2) return false;
    // Nanosecond times stay below 2^53 for 104 days of uptime, so doubles hold them exactly.
    const int64 = (at: number) => view.getInt32(at + 4, true) * 2 ** 32 + view.getUint32(at, true);
    const count = view.getUint8(5);
    const mask = view.getUint8(6);
    const epoch = view.getUint32(12, true);
    const index = int64(16);
    if (epoch !== this.epoch) {
      this.epoch = epoch;
      this.channels = Array.from({ length: count }, () => new Float32Array(Stream.capacity));
      this.end = index;
    }
    this.rate = view.getUint32(8, true);
    this.index = index;
    this.pts = int64(24);
    this.npf = view.getFloat64(32, true);

    const sent = this.channels.map((_, channel) => channel).filter((channel) => mask & (1 << channel));
    const samples = new Int16Array(buffer, 40);
    const frames = sent.length ? Math.floor(samples.length / sent.length) : 0;
    const wrap = Stream.capacity - 1;
    this.channels.forEach((data, channel) => {
      const offset = sent.indexOf(channel);
      // Silence gaps, and channels this device doesn't get, so stale audio is never played.
      for (let i = Math.max(this.end, index - Stream.capacity); i < index; i++) data[i & wrap] = 0;
      for (let f = 0; f < frames; f++) data[(index + f) & wrap] = offset < 0 ? 0 : samples[f * sent.length + offset] / 32767;
    });
    this.end = Math.max(this.end, index + frames);
    return true;
  }
}

interface Biquad {
  b0: number; b1: number; b2: number; a1: number; a2: number;
  z1: [number, number];
  z2: [number, number];
}

/** Renders a `Stream` for one speaker. */
export class Renderer {
  render: Render = { role: "stereo", delaySeconds: 0, gain: 1, mix: [[1, 0], [0, 1]], punch: 0 };
  volume = 0;
  locked = false;
  errorMs = 0;
  ratioPpm = 0;
  underruns = 0;
  resyncs = 0;
  private pos = 0;
  private integral = 0;
  private delay = 0;
  private gain = 0;
  private master = 0;
  private mix = [new Float64Array(8), new Float64Array(8)];
  private edges = "";
  private filters: (Biquad | undefined)[] = [];
  private fast = 0;
  private slow = 0;
  private gate = 0;

  /** Stream frame that should be heard at cluster time `ns`, before this speaker's own delay. */
  static target(stream: Stream, ns: number) {
    return stream.index + (ns - stream.pts) / stream.npf;
  }

  /** Whether all the audio for `frames` frames heard from cluster time `ns` has arrived. */
  isReady(stream: Stream, ns: number, frames: number, outNs: number) {
    // The delay moves gradually, so go by where it is now if that needs newer audio.
    const delay = this.locked ? Math.min(this.delay, this.render.delaySeconds) : this.render.delaySeconds;
    return Renderer.target(stream, ns + frames * outNs) - delay * stream.rate + 8 <= stream.end;
  }

  /** Fills `left` and `right`, whose first sample is heard at cluster time `ns`. Frames are `outNs` cluster ns apart. */
  process(stream: Stream, ns: number, outNs: number, left: Float32Array, right: Float32Array) {
    const { render, mix } = this;
    const frames = left.length;
    const outRate = 1e9 / outNs;
    const target = Renderer.target(stream, ns);
    let error = (target - this.pos) / stream.rate;
    if (!this.locked || Math.abs(error) > RESYNC_SECONDS) {
      if (this.locked) this.resyncs++;
      this.pos = target;
      this.integral = 0;
      this.gain = 0; // fade in after a jump
      this.delay = render.delaySeconds;
      this.locked = true;
      error = 0;
    }
    this.integral = clamp(this.integral + (KI * error * frames) / outRate, MAX_CORRECTION);
    const correction = clamp(KP * error + this.integral, MAX_CORRECTION);
    const step = (outNs / stream.npf) * (1 + correction);
    const gainPole = pole(GAIN_TAU, outRate);
    const mixPole = pole(MIX_TAU, outRate);
    const slew = DELAY_SLEW / outRate;
    const wrap = Stream.capacity - 1;
    const wanted = (side: number, channel: number) => render.mix[side]?.[channel] ?? 0;
    const used = stream.channels.map((_, c) => c).filter((c) => mix[0][c] || mix[1][c] || wanted(0, c) || wanted(1, c));
    let missing = false;

    for (let k = 0; k < frames; k++) {
      this.delay += clamp(render.delaySeconds - this.delay, slew);
      this.gain += (render.gain - this.gain) * gainPole;
      this.master += (this.volume - this.master) * gainPole;
      const at = this.pos - this.delay * stream.rate;
      const i = Math.floor(at);
      const t = at - i;
      const ready = i + 3 <= stream.end && i > stream.end - Stream.capacity;
      let l = 0;
      let r = 0;
      for (const c of used) {
        mix[0][c] += (wanted(0, c) - mix[0][c]) * mixPole;
        mix[1][c] += (wanted(1, c) - mix[1][c]) * mixPole;
        if (!ready) continue;
        const data = stream.channels[c];
        const xm1 = data[(i - 1) & wrap], x0 = data[i & wrap], x1 = data[(i + 1) & wrap], x2 = data[(i + 2) & wrap];
        const c1 = 0.5 * (x1 - xm1);
        const c2 = xm1 - 2.5 * x0 + 2 * x1 - 0.5 * x2;
        const c3 = 0.5 * (x2 - xm1) + 1.5 * (x0 - x1);
        const x = ((c3 * t + c2) * t + c1) * t + x0;
        l += mix[0][c] * x;
        r += mix[1][c] * x;
      }
      missing ||= !ready;
      left[k] = l * this.gain * this.master;
      right[k] = r * this.gain * this.master;
      this.pos += step;
    }
    for (const side of mix) for (const c of used) if (Math.abs(side[c]) < 1e-6) side[c] = 0;
    this.applyBand(left, right, outRate);
    this.applyPunch(left, right, outRate);
    if (missing) this.underruns++;
    this.errorMs = error * 1000;
    this.ratioPpm = correction * 1e6;
  }

  private applyBand(left: Float32Array, right: Float32Array, rate: number) {
    const { lowHz = 0, highHz = 0 } = this.render;
    const edges = `${lowHz} ${highHz} ${rate.toFixed(0)}`;
    if (edges !== this.edges) {
      this.edges = edges;
      this.filters = [lowHz, lowHz, highHz, highHz].map((hz, k) => {
        if (hz <= 0) return undefined;
        // Keeps the running state, so that moving an edge doesn't click.
        const { z1, z2 } = this.filters[k] ?? { z1: [0, 0], z2: [0, 0] };
        const w = (2 * Math.PI * Math.min(hz, 0.45 * rate)) / rate;
        const alpha = Math.sin(w) / (2 * BUTTERWORTH_Q[k % 2]);
        const a0 = 1 + alpha;
        const highPass = k < 2;
        const b = highPass ? 1 + Math.cos(w) : 1 - Math.cos(w);
        return { b0: b / 2 / a0, b1: (highPass ? -b : b) / a0, b2: b / 2 / a0, a1: (-2 * Math.cos(w)) / a0, a2: (1 - alpha) / a0, z1, z2 };
      });
    }
    for (const f of this.filters) {
      if (!f) continue;
      [left, right].forEach((data, side) => {
        for (let k = 0; k < data.length; k++) {
          const x = data[k];
          const y = f.b0 * x + f.z1[side];
          f.z1[side] = f.b1 * x - f.a1 * y + f.z2[side];
          f.z2[side] = f.b2 * x - f.a2 * y;
          data[k] = y;
        }
      });
    }
  }

  private applyPunch(left: Float32Array, right: Float32Array, rate: number) {
    const { punch } = this.render;
    if (punch <= 0) return;
    const attack = pole(0.001, rate), release = pole(0.08, rate), average = pole(0.25, rate);
    for (let k = 0; k < left.length; k++) {
      const level = Math.max(Math.abs(left[k]), Math.abs(right[k]));
      this.fast += (level - this.fast) * (level > this.fast ? attack : release);
      this.slow += (this.fast - this.slow) * average;
      const open = Math.min(1, Math.max(0, this.fast / (this.slow + 1e-4) - 1.4));
      this.gate += (open - this.gate) * (open > this.gate ? attack : release);
      const g = 1 - punch * (1 - this.gate);
      left[k] *= g;
      right[k] *= g;
    }
  }
}

const median = (values: number[]) => [...values].sort((a, b) => a - b)[values.length >> 1] ?? 0;

/** Leader time from this device's clock. The exchanges with the shortest round trips are the least delayed, so only those count. */
export class ClusterClock {
  private samples: { offset: number; trip: number }[] = [];
  offset = 0; // cluster ns minus local ns
  jitterMs = 0;
  tripMs = 0;
  count = 0;

  /** Times in ns: sent and received here (t1, t4), received and answered by the leader (t2, t3). */
  add(t1: number, t2: number, t3: number, t4: number) {
    this.samples.push({ offset: (t2 - t1 + (t3 - t4)) / 2, trip: t4 - t1 - (t3 - t2) });
    if (this.samples.length > 48) this.samples.shift();
    const shortest = Math.min(...this.samples.map((s) => s.trip));
    const good = this.samples.filter((s) => s.trip <= shortest + 1e6).map((s) => s.offset);
    this.offset = median(good);
    this.jitterMs = Math.sqrt(good.reduce((sum, o) => sum + (o - this.offset) ** 2, 0) / good.length) / 1e6;
    this.tripMs = shortest / 1e6;
    this.count++;
  }
}

/** When the sound at a given audio-context time is heard, in local ns. Browsers report this in jumps, so it takes the median. */
export class OutputClock {
  private samples: number[] = [];
  private offset = 0;

  constructor(private context: AudioContext) {}

  update() {
    const { context } = this;
    const stamp = context.getOutputTimestamp?.();
    // Browsers without output timestamps: assume the reported latency.
    const offset = stamp?.contextTime && stamp.performanceTime
      ? stamp.performanceTime / 1000 - stamp.contextTime
      : performance.now() / 1000 - context.currentTime + (context.outputLatency || context.baseLatency || 0);
    // The device paused or switched outputs: start over.
    if (Math.abs(offset - this.offset) > 0.05) this.samples = [];
    this.samples.push(offset);
    if (this.samples.length > 64) this.samples.shift();
    this.offset = median(this.samples);
  }

  heardAt(contextTime: number) {
    return (contextTime + this.offset) * 1e9;
  }

  /** Context time at which something has to start to be heard at `localNs`. */
  contextTime(localNs: number) {
    return localNs / 1e9 - this.offset;
  }
}

/** A calibration chirp (Chirp in Calibration.swift): 50 ms between 4 and 16 kHz. */
export function chirp(up: boolean, rate: number, amplitude = 0.35): Float32Array {
  const duration = 0.05;
  const [from, to] = up ? [4_000, 16_000] : [16_000, 4_000];
  return Float32Array.from({ length: Math.round(duration * rate) }, (_, i) => {
    const t = i / rate;
    const x = t / duration;
    const edge = Math.min(x, 1 - x, 0.1);
    return amplitude * Math.sin(2 * Math.PI * (from * t + (0.5 * (to - from) * t * t) / duration)) * 0.5 * (1 - Math.cos(10 * Math.PI * edge));
  });
}
