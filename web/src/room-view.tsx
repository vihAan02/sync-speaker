import { animate, type JSAnimation } from "animejs";
import { ToggleGroup } from "radix-ui";
import { useCallback, useEffect, useRef } from "react";
import { gainDb } from "./format";
import { reducedMotion, useReveal } from "./motion";
import { roleNames } from "./roles";
import { drawRoom, type Positions } from "./room";
import type { Point, Send, UIState } from "./types";
import { Card, StatusBadge, type Tone } from "./ui";

export function RoomView({ state, send }: { state: UIState; send: Send }) {
  const root = useReveal<HTMLDivElement>();
  const { room } = state;
  const placed = Object.keys(room.speakers).length > 0;
  const [tracking, tone] = trackingStatus(room);

  return (
    <div ref={root} className="flex flex-col gap-6">
      <Card data-reveal className="relative p-0">
        <RoomMap state={state} />
        <div className="pointer-events-none absolute inset-x-3 top-3 flex items-center justify-between gap-2">
          <StatusBadge tone={tone}>{tracking}</StatusBadge>
          {placed ? (
            <span className="eyebrow rounded bg-card/85 px-1.5 py-0.5">{room.anchored ? "Placed with ARKit" : "Estimated"}</span>
          ) : null}
        </div>
        {!placed ? (
          <div className="absolute inset-0 grid place-items-center p-8 text-center">
            <div className="max-w-64 space-y-1">
              <p className="font-medium">No room yet</p>
              <p className="text-muted-foreground">
                In the SyncSpeaker iPhone app, scan the room and tap each speaker to place it.
              </p>
            </div>
          </div>
        ) : null}
      </Card>

      <section data-reveal className="flex flex-col gap-3" aria-labelledby="spatial-heading">
        <h2 id="spatial-heading" className="font-medium">Spatial mode</h2>
        <ToggleGroup.Root
          type="single"
          value={state.spatialMode}
          onValueChange={(mode) => mode && send({ cmd: "spatialMode", text: mode })}
          className="grid grid-cols-2 gap-1 rounded-lg bg-muted p-1"
          aria-label="Spatial mode"
        >
          {[["off", "Off"], ["sweetSpot", "Sweet spot"]].map(([mode, label]) => (
            <ToggleGroup.Item
              key={mode}
              value={mode}
              className="h-10 rounded-md font-medium text-muted-foreground transition-all outline-none hover:text-foreground focus:z-10 focus-visible:ring-[3px] focus-visible:ring-ring/50 data-[state=on]:bg-card data-[state=on]:text-foreground data-[state=on]:shadow-card dark:data-[state=on]:bg-white/12"
            >
              {label}
            </ToggleGroup.Item>
          ))}
        </ToggleGroup.Root>
        <p className="text-pretty text-muted-foreground">
          {state.spatialMode === "sweetSpot"
            ? "Every speaker is delayed and leveled so they all reach you together, and each side stays on the correct side as you move."
            : "All speakers play in lockstep with fixed channels. Turn on Sweet spot to follow where you are."}
        </p>
      </section>
    </div>
  );
}

function trackingStatus(room: UIState["room"]): [string, Tone] {
  if (room.locked) return ["Position locked", "success"];
  if (room.tracking === "disconnected") return ["No phone", "neutral"];
  if (room.poseAgeMs != null && room.poseAgeMs > 2000) return ["Phone idle", "warning"];
  if (room.tracking === "normal") return ["Tracking", "success"];
  if (room.tracking === "waiting") return ["Waiting for phone", "warning"];
  if (room.tracking === "limited") return ["Tracking limited", "warning"];
  return ["Tracking unavailable", "warning"];
}

/** Flattens the points the map draws into numbers anime.js can tween. */
function positions({ room }: UIState): Positions {
  const points: Record<string, Point | undefined> = {
    ...room.speakers,
    head: room.head ?? room.listener,
    phone: room.head && room.listener,
    forward: room.forward,
  };
  return Object.fromEntries(Object.entries(points).flatMap(([key, p]) => (p ? [[`${key}.x`, p.x], [`${key}.z`, p.z]] : [])));
}

function describe({ room, speakers }: UIState) {
  const at = (p: Point) => `at ${p.x.toFixed(1)}, ${p.z.toFixed(1)} m`;
  const parts = speakers.map(({ id, target }) => {
    const p = room.speakers[id] as Point | undefined;
    return `Speaker ${id}${p ? ` ${at(p)}` : ""}, ${roleNames[target.role]}, ${(target.delaySeconds * 1000).toFixed(1)} ms, ${gainDb(target.gain)}`;
  });
  const head = room.head ?? room.listener;
  if (head) parts.push(`You ${at(head)}${room.locked ? ", locked" : ""}`);
  return `Room map. ${parts.join(". ")}.`;
}

/** Canvas map whose positions glide between the leader's 5 Hz snapshots. */
function RoomMap({ state }: { state: UIState }) {
  const canvas = useRef<HTMLCanvasElement>(null);
  const shown = useRef<Positions>({});
  const latest = useRef(state);
  const frame = useRef(0);
  const tween = useRef<JSAnimation>(undefined);
  latest.current = state;

  const draw = useCallback(() => {
    cancelAnimationFrame(frame.current);
    frame.current = requestAnimationFrame(() => {
      if (canvas.current) drawRoom(canvas.current, latest.current, shown.current);
    });
  }, []);

  useEffect(() => {
    const from = shown.current;
    const next = positions(state);
    const moving: Positions = {};
    shown.current = { ...next };
    for (const key in next) {
      // Things that just appeared (or reappeared) snap into place; everything else glides.
      if (from[key] == null || from[key] === next[key] || reducedMotion()) continue;
      shown.current[key] = from[key];
      moving[key] = next[key];
    }
    tween.current?.cancel();
    if (Object.keys(moving).length) {
      tween.current = animate(shown.current, { ...moving, duration: 240, ease: "outQuad", onUpdate: draw });
    }
    draw();
  }, [state, draw]);

  useEffect(() => {
    const observer = new ResizeObserver(draw);
    observer.observe(canvas.current!);
    const scheme = matchMedia("(prefers-color-scheme: dark)");
    scheme.addEventListener("change", draw);
    document.fonts.ready.then(draw);
    return () => {
      observer.disconnect();
      scheme.removeEventListener("change", draw);
      cancelAnimationFrame(frame.current);
      tween.current?.cancel();
    };
  }, [draw]);

  return <canvas ref={canvas} role="img" aria-label={describe(state)} className="block h-[min(52dvh,420px)] w-full" />;
}
