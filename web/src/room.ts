import { gainDb } from "./format";
import type { Point, SpeakerID, UIState } from "./types";

/** Points on the map, already smoothed by the caller, as `<A | B | head | phone | forward>.<x | z>`. */
export type Positions = Record<string, number>;

const SANS = '"Geist Variable", ui-sans-serif, system-ui, sans-serif';
const MONO = '"Geist Mono Variable", ui-monospace, Menlo, monospace';

/** Top-down room map: speakers, listener, facing direction, and each speaker's delay and gain. */
export function drawRoom(canvas: HTMLCanvasElement, { nodes, room, spatialMode }: UIState, positions: Positions) {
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
  const speakers = (["A", "B"] as SpeakerID[]).flatMap((id) => {
    const p = at(id);
    return p ? [{ id, p, node: nodes.find((n) => n.speaker === id) }] : [];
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
  /** Text on a small plate so paths and grid never cross it. */
  const label = (text: string, x: number, y: number) => {
    plate(x, y, ctx.measureText(text).width + 10, 18, 4, surface);
    ctx.fillStyle = muted;
    ctx.fillText(text, x, y + 0.5);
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
  for (const { id, p, node } of speakers) {
    const s = toScreen(p);
    const text = node?.connected ? `${id} · ${node.target.channel}` : id;
    ctx.font = `600 12px ${MONO}`;
    plate(s.x, s.y, Math.max(32, ctx.measureText(text).width + 18), 26, 6, node?.connected ? ink : surface);
    if (!node?.connected) {
      // Position known, but no Mac connected there.
      ctx.setLineDash([3, 3]);
      ctx.strokeStyle = muted;
      ctx.lineWidth = 1;
      ctx.stroke();
      ctx.setLineDash([]);
    }
    ctx.fillStyle = node?.connected ? surface : muted;
    ctx.fillText(text, s.x, s.y + 0.5);
    if (node?.connected) {
      ctx.font = `400 11px ${MONO}`;
      label(`${(node.target.delaySeconds * 1000).toFixed(1)} ms · ${gainDb(node.target.gain)}`, s.x, s.y + 28);
    }
  }

  if (!head) return;
  if (phone && !room.locked) {
    const s = toScreen(phone);
    disc(s.x, s.y, 2.5, muted);
  }
  const h = toScreen(head);
  ctx.globalAlpha = 0.16;
  disc(h.x, h.y, 18, accent);
  ctx.globalAlpha = 1;
  // The label goes behind the head: the facing arrow and the held phone are in front of it.
  let behind = { x: 0, z: 1 };
  const length = forward ? Math.hypot(forward.x, forward.z) : 0;
  if (forward && length > 1e-3) {
    const f = { x: forward.x / length, z: forward.z / length };
    behind = { x: -f.x, z: -f.z };
    ctx.lineCap = "round";
    line(h.x + f.x * 10, h.y + f.z * 10, h.x + f.x * 28, h.y + f.z * 28, accent, 2.5);
  }
  disc(h.x, h.y, 7, accent);
  ctx.font = `500 12px ${SANS}`;
  label(room.locked ? "You · locked" : "You", h.x + behind.x * 30, h.y + behind.z * 30);
}
