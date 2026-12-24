import { cn } from "cn";
import { ChevronDown, RotateCcw } from "lucide-react";
import { Collapsible } from "radix-ui";
import type { ReactNode } from "react";
import { fixed } from "./format";
import { LevelMeter, PulseBars, useReveal } from "./motion";
import type { NodeState, Send, UIState } from "./types";
import { Button, Card, CardTitle, Slider, StatusBadge, toneDot, toneText, type Tone } from "./ui";
import { useDraft } from "./use-draft";

export function SpeakersView({ state, send }: { state: UIState; send: Send }) {
  const root = useReveal<HTMLDivElement>();

  return (
    <div ref={root} className="flex flex-col gap-4">
      <div data-reveal>
        <SyncSummary nodes={state.nodes} />
      </div>
      {state.nodes.map((node) => (
        <div data-reveal key={node.speaker}>
          <NodeCard node={node} />
        </div>
      ))}
      {state.nodes.length < 2 ? (
        <div data-reveal className="rounded-xl border border-dashed p-4">
          <p className="font-medium">Speaker B isn’t connected</p>
          <p className="mt-0.5 text-muted-foreground">
            Open SyncSpeaker on the second MacBook and choose Follower (B). It finds the leader on its own.
          </p>
        </div>
      ) : null}
      <div data-reveal>
        <CalibrationCard state={state} send={send} />
      </div>
      <div data-reveal>
        <OutputCard state={state} send={send} />
      </div>
    </div>
  );
}

function SyncSummary({ nodes }: { nodes: NodeState[] }) {
  const worst = Math.max(0, ...nodes.filter((n) => n.playout.locked).map((n) => Math.abs(n.playout.errorMs)));
  const allLocked = nodes.length >= 2 && nodes.every((n) => n.playout.locked);
  const [label, tone]: [string, Tone] =
    nodes.length < 2 ? ["One speaker", "warning"]
      : !allLocked ? ["Locking…", "warning"]
        : worst < 1 ? ["In sync", "success"]
          : ["Drifting", "destructive"];

  return (
    <div className="flex items-end justify-between gap-4 pt-1">
      <div>
        <p className="eyebrow">Playback sync</p>
        <p role="status" className="mt-1 flex items-center gap-2 text-2xl leading-8 font-semibold tracking-tight">
          <span aria-hidden className={cn("size-2 rounded-full", toneDot[tone])} />
          {label}
        </p>
      </div>
      {allLocked ? (
        <p className="text-right">
          <span className="num text-2xl leading-8 font-medium">{worst.toFixed(2)}</span>
          <span className="num ml-1 text-xs text-muted-foreground">ms worst</span>
        </p>
      ) : null}
    </div>
  );
}

function Stat({ label, value, tone }: { label: string; value: string | number; tone?: Tone | false }) {
  return (
    <div className="min-w-0">
      <dt className="truncate text-xs text-muted-foreground">{label}</dt>
      <dd className={cn("num truncate font-medium", tone && toneText[tone])}>{value}</dd>
    </div>
  );
}

function NodeCard({ node }: { node: NodeState }) {
  const { playout: p, clock: c } = node;
  const leader = node.role === "leader";
  const [badge, tone]: [string, Tone] = !node.connected
    ? ["Offline", "neutral"]
    : !p.locked
      ? ["Waiting", "warning"]
      : [`${p.errorMs.toFixed(2)} ms`, Math.abs(p.errorMs) < 1 ? "success" : "destructive"];

  return (
    <Card className="gap-3">
      <div className="flex items-start gap-0.5">
        <div className="flex min-w-0 flex-1 flex-col gap-0.5">
          <p className="eyebrow">Speaker {node.speaker} · {node.role}</p>
          <CardTitle className="truncate">{node.name}</CardTitle>
        </div>
        <StatusBadge tone={tone} mono={p.locked}>
          <span className="sr-only">Sync error </span>{badge}
        </StatusBadge>
      </div>
      <Collapsible.Root>
        <dl className="grid grid-cols-3 gap-3">
          <Stat label="Buffer" value={fixed(p.bufferMs, 0, "ms")} />
          {leader
            ? <Stat label="Clock" value="reference" />
            : <Stat label="Clock jitter" value={fixed(c.jitterMs, 3, "ms")} tone={c.jitterMs > 0.5 && "warning"} />}
          <Stat label="Underruns" value={p.underruns} />
        </dl>
        <Collapsible.Content className="data-[state=closed]:animate-out data-[state=closed]:fade-out-0 data-[state=open]:animate-in data-[state=open]:fade-in-0">
          <div className="my-3 h-px bg-border" />
          <dl className="grid grid-cols-2 gap-3 sm:grid-cols-3">
            {!leader && <Stat label="Round trip" value={fixed(c.rttMs, 1, "ms")} />}
            {!leader && <Stat label="Clock skew" value={fixed(c.skewPpm, 1, "ppm")} />}
            <Stat label="Drift correction" value={fixed(p.ratioPpm, 0, "ppm")} />
            <Stat label="Output latency" value={fixed(p.outputLatencyMs, 1, "ms")} />
            <Stat label="Calibration trim" value={fixed(p.trimMs, 2, "ms")} />
            <Stat label="Spatial delay" value={fixed(p.delayMs, 2, "ms")} />
            <Stat label="Channel" value={node.target.channel} />
            <Stat label="Resyncs" value={p.resyncs} />
            <Stat label="Peak" value={fixed(p.peakDb, 0, "dB")} />
          </dl>
        </Collapsible.Content>
        <Collapsible.Trigger asChild>
          <Button variant="ghost" className="group -mx-2 mt-2 h-9 gap-1 rounded-md px-2 text-[0.8rem] text-muted-foreground">
            <span className="group-data-[state=open]:hidden">Details</span>
            <span className="hidden group-data-[state=open]:inline">Less</span>
            <ChevronDown aria-hidden className="size-3.5 transition-transform group-data-[state=open]:rotate-180" />
          </Button>
        </Collapsible.Trigger>
      </Collapsible.Root>
    </Card>
  );
}

function CalibrationCard({ state, send }: { state: UIState; send: Send }) {
  const { status, message, baselineMeters, residualMs } = state.calibration;
  const running = status === "running";
  const ready = state.nodes.length >= 2;

  return (
    <Card>
      <div className="flex flex-col gap-1">
        <CardTitle>Calibrate sync</CardTitle>
        <div className="text-pretty text-muted-foreground">
          Each MacBook plays a short chirp while both listen. Run it twice in a quiet room; the second offset should be
          under 0.5 ms.
        </div>
      </div>
      {baselineMeters != null || residualMs != null ? (
        <dl className="grid grid-cols-2 gap-3 rounded-lg bg-muted/60 px-3 py-2.5">
          {baselineMeters != null && <Stat label="Spacing" value={fixed(baselineMeters, 2, "m")} />}
          {residualMs != null && (
            <Stat label="Measured offset" value={fixed(residualMs, 2, "ms")} tone={Math.abs(residualMs) >= 0.5 && "warning"} />
          )}
        </dl>
      ) : null}
      {message ? (
        <p role="status" className={status === "failed" ? "text-destructive" : "text-muted-foreground"}>{message}</p>
      ) : null}
      <div className="flex flex-wrap gap-2">
        <Button className="h-11 min-w-36 flex-1 gap-2 px-2.5 sm:flex-none" disabled={running || !ready} onClick={() => send({ cmd: "calibrateSync" })}>
          {running ? <PulseBars /> : null}
          {running ? "Listening…" : "Calibrate"}
        </Button>
        <Button variant="outline" className="h-11 gap-2 px-2.5" disabled={running} onClick={() => send({ cmd: "resetTrim" })}>
          <RotateCcw aria-hidden />
          Reset trim
        </Button>
      </div>
      {!ready ? <p className="text-xs text-muted-foreground">Needs both speakers connected.</p> : null}
    </Card>
  );
}

function OutputCard({ state, send }: { state: UIState; send: Send }) {
  const { capture, music } = state;
  const latency = useDraft(state.playoutLatencyMs, { onCommit: (value) => send({ cmd: "playoutLatency", value }) });
  const musicVolume = useDraft(music.volume ?? 0, {
    onChange: (value) => send({ cmd: "music", action: "volume", value }),
    every: 150,
  });
  const captureTone = capture.error ? "text-destructive" : "text-muted-foreground";

  return (
    <Card>
      <CardTitle>Output</CardTitle>
      <div className="flex flex-col gap-5">
        <Field label="Playout latency" value={`${Math.round(latency.value[0])} ms`} hint="Higher survives weaker Wi-Fi. Changing it briefly re-syncs playback.">
          <Slider min={80} max={800} step={10} aria-label="Playout latency" {...latency} />
        </Field>
        {music.running && music.volume != null ? (
          <Field label="Music.app volume" value={Math.round(musicVolume.value[0])}>
            <Slider min={0} max={100} step={1} aria-label="Music.app volume" {...musicVolume} />
          </Field>
        ) : null}
        <div className="h-px bg-border" />
        <div className="flex flex-col gap-2">
          <div className="flex items-baseline justify-between gap-3">
            <span className="font-medium">Source</span>
            <span className={cn("num text-xs", captureTone)}>
              {capture.error ? "Error" : capture.active ? `${fixed(capture.sampleRate / 1000, 1, "kHz")} · ${fixed(capture.levelDb, 0, "dBFS")}` : "Off"}
            </span>
          </div>
          <LevelMeter db={capture.active ? capture.levelDb : -120} />
          <p className={cn("text-xs", captureTone)}>
            {capture.error ?? (capture.dropped > 0 ? `${capture.dropped} blocks dropped` : "System audio tap on the leader, muted locally.")}
          </p>
        </div>
      </div>
    </Card>
  );
}

function Field({ label, value, hint, children }: { label: string; value: string | number; hint?: string; children: ReactNode }) {
  return (
    <div className="flex flex-col gap-3">
      <div className="flex items-baseline justify-between gap-3">
        <span className="font-medium">{label}</span>
        <span className="num text-xs text-muted-foreground">{value}</span>
      </div>
      {children}
      {hint ? <p className="text-xs text-muted-foreground">{hint}</p> : null}
    </div>
  );
}
