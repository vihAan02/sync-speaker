import { animate, type JSAnimation } from "animejs";
import { ToggleGroup } from "radix-ui";
import { useCallback, useEffect, useId, useRef, type ReactNode } from "react";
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
      <Card data-reveal className="gap-0 p-0">
        <div className="flex items-center justify-between gap-2 px-4 pt-4">
          <StatusBadge tone={tone}>{tracking}</StatusBadge>
          {placed ? <span className="eyebrow">{room.anchored ? "Placed with ARKit" : "Estimated"}</span> : null}
        </div>
        {placed || room.head || room.listener ? <RoomMap state={state} /> : null}
        {!placed ? (
          <div className="mx-auto max-w-72 space-y-1 px-4 py-12 text-center">
            <p className="font-medium">No room yet</p>
            <p className="text-balance text-muted-foreground">
              In the SyncSpeaker iPhone app, scan the room and tap each speaker to place it.
            </p>
          </div>
        ) : null}
      </Card>

      <Setting
        title="Spatial mode"
        options={[["off", "Off"], ["sweetSpot", "Sweet spot"]]}
        value={state.spatialMode}
        onChange={(mode) => send({ cmd: "spatialMode", text: mode })}
      >
        {state.spatialMode === "sweetSpot"
          ? "Every speaker is delayed and leveled so they all reach you together, and each side stays on the correct side as you move."
          : "All speakers play in lockstep with fixed channels. Turn on Sweet spot to follow where you are."}
      </Setting>
      <Setting
        title="Map mode"
        options={[["off", "Off"], ["on", "On"]]}
        value={state.mapMode ? "on" : "off"}
        onChange={(mode) => send({ cmd: "mapMode", value: mode === "on" ? 1 : 0 })}
      >
        {state.mapMode
          ? "Every speaker with a screen is showing a code. Scan the room in the iPhone app and walk past each one within 2\u00a0m, or up close for a phone."
          : "Turn on to have every speaker with a screen show a code. The iPhone app then places them without a tap."}
      </Setting>
    </div>
  );
}

/** A choice between a few options, with a line on what the current one does. */
function Setting({ title, options, value, onChange, children }: {
  title: string; options: [string, string][]; value: string; onChange: (value: string) => void; children: ReactNode;
}) {
  const id = useId();
  return (
    <section data-reveal className="flex flex-col gap-3" aria-labelledby={id}>
      <h2 id={id} className="font-medium">{title}</h2>
      <ToggleGroup.Root
        type="single"
        value={value}
        onValueChange={(next) => next && onChange(next)}
        className="grid grid-cols-2 gap-1 rounded-lg bg-muted p-1"
        aria-labelledby={id}
      >
        {options.map(([option, label]) => (
          <ToggleGroup.Item
            key={option}
            value={option}
            className="h-10 rounded-md font-medium text-muted-foreground transition-all outline-none hover:text-foreground focus:z-10 focus-visible:ring-[3px] focus-visible:ring-ring/50 data-[state=on]:bg-card data-[state=on]:text-foreground data-[state=on]:shadow-card"
          >
            {label}
          </ToggleGroup.Item>
        ))}
      </ToggleGroup.Root>
      <p className="text-pretty text-muted-foreground">{children}</p>
    </section>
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
    document.fonts.ready.then(draw);
    return () => {
      observer.disconnect();
      cancelAnimationFrame(frame.current);
      tween.current?.cancel();
    };
  }, [draw]);

  return <canvas ref={canvas} role="img" aria-label={describe(state)} className="block h-[min(52dvh,420px)] w-full" />;
}
