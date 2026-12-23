import { gainDb } from "./format";
import { roleCodes } from "./roles";
import type { Point, UIState } from "./types";

/** Points on the map, already smoothed by the caller, as `<speaker letter | head | phone | forward>.<x | z>`. */
export type Positions = Record<string, number>;

const SANS = '"Geist Variable", ui-sans-serif, system-ui, sans-serif';
const MONO = '"Geist Mono Variable", ui-monospace, Menlo, monospace';

interface Box { x: number; y: number; w: number; h: number }

const GAP = 3;

/** How far two centered boxes overlap on each axis. Positive on both means they touch. */
function overlap(a: Box, b: Box) {
  return { x: (a.w + b.w) / 2 + GAP - Math.abs(a.x - b.x), y: (a.h + b.h) / 2 + GAP - Math.abs(a.y - b.y) };
}

function covered(a: Box, others: Box[]) {
  return others.reduce((sum, b) => {
    const { x, y } = overlap(a, b);
    return sum + (x > 0 && y > 0 ? x * y : 0);
  }, 0);
}

/** Moves boxes that sit on top of each other, or of something fixed, apart along the shorter way, keeping them on the map. */
function separate(boxes: Box[], fixed: Box[], keepInside: (box: Box) => void) {
  for (let round = 0; round < 24; round++) {
    let moved = false;
    boxes.forEach((a, i) => [...fixed, ...boxes.slice(i + 1)].forEach((b, j) => {
      const { x, y } = overlap(a, b);
      if (x <= 0 || y <= 0) return;
      const axis = x < y ? "x" : "y";
      const push = Math.min(x, y) * (a[axis] <= b[axis] ? 1 : -1);
      const stays = j < fixed.length;
      a[axis] -= stays ? push : push / 2;
      if (!stays) b[axis] += push / 2;
      moved = true;
    }));
    boxes.forEach(keepInside);
    if (!moved) return;
  }
}

/** Top-down room map: speakers, listener, facing direction, and each speaker's delay and gain. */
export function drawRoom(canvas: HTMLCanvasElement, { speakers: all, room, spatialMode }: UIState, positions: Positions) {
  const dpr = window.devicePixelRatio || 1;
  const width = canvas.clientWidth;
  const height = canvas.clientHeight;
  if (canvas.width !== Math.round(width * dpr) || canvas.height !== Math.round(height * dpr)) {
    canvas.width = Math.round(width * dpr);
    canvas.height = Math.round(height * dpr);
  }
  const ctx = canvas.getContext("2d")!;
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  ctx.clearRect(0, 0, width, height);

  const at = (key: string): Point | undefined =>
    positions[`${key}.x`] == null ? undefined : { x: positions[`${key}.x`], z: positions[`${key}.z`] };
  const speakers = all.flatMap((speaker) => {
    const p = at(speaker.id);
    return p ? [{ ...speaker, p }] : [];
  });
  const head = at("head");
  const phone = at("phone");
  const forward = at("forward");
  const points = [...speakers.map((s) => s.p), ...(head ? [head] : []), ...(phone ? [phone] : [])];
  if (points.length === 0) return;

  const css = getComputedStyle(document.documentElement);
  const [ink, muted, surface, accent] = ["--foreground", "--muted-foreground", "--card", "--ring"].map((name) =>
    css.getPropertyValue(name).trim(),
  );

  const disc = (x: number, y: number, radius: number, color: string) => {
    ctx.fillStyle = color;
    ctx.beginPath();
    ctx.arc(x, y, radius, 0, Math.PI * 2);
    ctx.fill();
  };
  const line = (x1: number, y1: number, x2: number, y2: number, color: string, lineWidth: number) => {
    ctx.strokeStyle = color;
    ctx.lineWidth = lineWidth;
    ctx.beginPath();
    ctx.moveTo(x1, y1);
    ctx.lineTo(x2, y2);
    ctx.stroke();
  };
  const plate = (x: number, y: number, w: number, h: number, radius: number, color: string) => {
    ctx.fillStyle = color;
    ctx.beginPath();
    ctx.roundRect(x - w / 2, y - h / 2, w, h, radius);
    ctx.fill();
  };
  const keepInside = (box: Box) => {
    box.x = Math.max(box.w / 2 + 4, Math.min(width - box.w / 2 - 4, box.x));
    box.y = Math.max(box.h / 2 + 4, Math.min(height - box.h / 2 - 4, box.y));
  };
  /** Everything drawn so far that a label must not cover. */
  const taken: Box[] = [];
  /** Text on a small plate so paths and grid never cross it, at the first of the given spots that is free. */
  const label = (text: string, spots: (w: number) => [number, number][]) => {
    const w = ctx.measureText(text).width + 10;
    let best: Box | undefined;
    let least = Infinity;
    for (const [x, y] of spots(w)) {
      const box = { x, y, w, h: 18 };
      keepInside(box);
      const hidden = covered(box, taken);
      if (hidden < least) [best, least] = [box, hidden];
      if (hidden === 0) break;
    }
    if (!best) return;
    taken.push(best);
    plate(best.x, best.y, w, 18, 4, surface);
    ctx.fillStyle = muted;
    ctx.fillText(text, best.x, best.y + 0.5);
  };

  // Fit everything with a margin, capping the scale so a lone pair of speakers isn't huge.
  const pad = 0.9;
  const xs = points.map((p) => p.x);
  const zs = points.map((p) => p.z);
  const [minX, maxX] = [Math.min(...xs) - pad, Math.max(...xs) + pad];
  const [minZ, maxZ] = [Math.min(...zs) - pad, Math.max(...zs) + pad];
  const scale = Math.min(width / (maxX - minX), height / (maxZ - minZ), 150);
  const cx = (minX + maxX) / 2;
  const cz = (minZ + maxZ) / 2;
  const toScreen = (p: Point) => ({ x: width / 2 + (p.x - cx) * scale, y: height / 2 + (p.z - cz) * scale });

  // Half-metre dot grid.
  const halfX = width / 2 / scale;
  const halfZ = height / 2 / scale;
  ctx.globalAlpha = 0.28;
  for (let x = Math.floor((cx - halfX) * 2) / 2; x <= cx + halfX; x += 0.5) {
    for (let z = Math.floor((cz - halfZ) * 2) / 2; z <= cz + halfZ; z += 0.5) {
      const s = toScreen({ x, z });
      disc(s.x, s.y, Number.isInteger(x) && Number.isInteger(z) ? 1.4 : 0.8, muted);
    }
  }
  ctx.globalAlpha = 1;

  // Sound paths from each speaker to the listener's head.
  if (head && spatialMode === "sweetSpot") {
    const h = toScreen(head);
    ctx.setLineDash([3, 5]);
    ctx.globalAlpha = 0.6;
    for (const { p } of speakers) {
      const s = toScreen(p);
      line(s.x, s.y, h.x, h.y, muted, 1);
    }
    ctx.setLineDash([]);
    ctx.globalAlpha = 1;
  }

  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  const h = head && toScreen(head);
  // The label goes behind the head: the facing arrow and the held phone are in front of it.
  let facing: { x: number; z: number } | undefined;
  const length = forward ? Math.hypot(forward.x, forward.z) : 0;
  if (forward && length > 1e-3) facing = { x: forward.x / length, z: forward.z / length };

  ctx.font = `600 12px ${MONO}`;
  const plates = speakers.map(({ id, p, connected, target }) => {
    const s = toScreen(p);
    const text = connected ? `${id} · ${roleCodes[target.role]}` : id;
    return { x: s.x, y: s.y, w: Math.max(32, ctx.measureText(text).width + 18), h: 26, text, connected, target, from: s };
  });
  if (h) taken.push({ x: h.x, y: h.y, w: 36, h: 36 });
  if (h && facing) taken.push({ x: h.x + facing.x * 19, y: h.y + facing.z * 19, w: 20, h: 20 });
  separate(plates, taken, keepInside);
  taken.push(...plates);

  for (const box of plates) {
    // A speaker that had to make room points back at its real spot.
    if (Math.hypot(box.x - box.from.x, box.y - box.from.y) > 8) {
      line(box.from.x, box.from.y, box.x, box.y, muted, 1);
      disc(box.from.x, box.from.y, 2, muted);
    }
  }
  for (const { x, y, w, h: tall, text, connected } of plates) {
    ctx.font = `600 12px ${MONO}`;
    plate(x, y, w, tall, 6, connected ? ink : surface);
    if (!connected) {
      // Position known, but nothing connected there.
      ctx.setLineDash([3, 3]);
      ctx.strokeStyle = muted;
      ctx.lineWidth = 1;
      ctx.stroke();
      ctx.setLineDash([]);
    }
    ctx.fillStyle = connected ? surface : muted;
    ctx.fillText(text, x, y + 0.5);
  }

  if (h) {
    if (phone && !room.locked) {
      const s = toScreen(phone);
      disc(s.x, s.y, 2.5, muted);
    }
    ctx.globalAlpha = 0.16;
    disc(h.x, h.y, 18, accent);
    ctx.globalAlpha = 1;
    if (facing) {
      ctx.lineCap = "round";
      line(h.x + facing.x * 10, h.y + facing.z * 10, h.x + facing.x * 28, h.y + facing.z * 28, accent, 2.5);
    }
    disc(h.x, h.y, 7, accent);
    ctx.font = `500 12px ${SANS}`;
    const behind = facing ? { x: -facing.x, z: -facing.z } : { x: 0, z: 1 };
    label(room.locked ? "You · locked" : "You", (w) => [
      [h.x + behind.x * 30, h.y + behind.z * 30],
      [h.x, h.y + 30], [h.x, h.y - 30], [h.x + 24 + w / 2, h.y], [h.x - 24 - w / 2, h.y],
    ]);
  }

  ctx.font = `400 11px ${MONO}`;
  for (const { x, y, w, connected, target } of plates) {
    if (!connected) continue;
    label(`${(target.delaySeconds * 1000).toFixed(1)} ms · ${gainDb(target.gain)}`, (wide) => [
      [x, y + 26], [x, y - 26], [x + (w + wide) / 2 + 4, y], [x - (w + wide) / 2 - 4, y], [x, y + 46], [x, y - 46],
    ]);
  }
}
