import { cn } from "cn";
import { AudioLines, ChevronDown, Laptop, Minus, Monitor, Plus, Smartphone, Speaker as SpeakerIcon, Tablet, Trash2, Tv, TriangleAlert } from "lucide-react";
import { Collapsible } from "radix-ui";
import type { ReactNode } from "react";
import { fixed } from "./format";
import { LevelMeter, PulseBars, useReveal } from "./motion";
import { roleNames, type Role } from "./roles";
import type { Send, Speaker, SpeakerKind, UIState } from "./types";
import { Button, Card, CardTitle, Select, Slider, StatusBadge, toneDot, toneText, type Tone } from "./ui";
import { useDraft } from "./use-draft";

const kinds: Record<SpeakerKind, [string, typeof Laptop]> = {
  mac: ["Mac", Laptop],
  phone: ["Phone", Smartphone],
  tablet: ["Tablet", Tablet],
  computer: ["Computer", Monitor],
  tv: ["TV", Tv],
  speaker: ["Speaker", SpeakerIcon],
};

const roleGroups: [string, Role[]][] = [
  ["The whole mix", ["stereo", "mono"]],
  ["Surround", ["left", "right", "center", "sideLeft", "sideRight", "backLeft", "backRight"]],
  ["Part of the sound", ["effects", "subwoofer", "band"]],
];

const bandPresets: [string, number[]][] = [["Bass", [20, 200]], ["Voice", [200, 4000]], ["Treble", [4000, 20000]]];

export function SpeakersView({ state, send }: { state: UIState; send: Send }) {
  const root = useReveal<HTMLDivElement>();

  return (
    <div ref={root} className="flex flex-col gap-4">
      <div data-reveal>
        <SyncSummary speakers={state.speakers.filter((s) => s.connected)} />
      </div>
      {state.outdated.map((name) => (
        <div key={name} role="alert" className="flex gap-2.5 rounded-xl border bg-card p-4">
          <TriangleAlert aria-hidden className="mt-0.5 size-4 shrink-0 text-warning" />
          <p className="text-pretty">
            <span className="font-medium">{name} can’t play along yet.</span> Install the same SyncSpeaker version there as on {state.leaderName}.
          </p>
        </div>
      ))}
      {state.speakers.map((speaker, index) => (
        <div data-reveal key={speaker.id}>
          <SpeakerCard speaker={speaker} leader={index === 0} send={send} />
        </div>
      ))}
      <div data-reveal>
        <AddCard state={state} send={send} />
      </div>
      <div data-reveal>
        <CalibrationCard state={state} send={send} />
      </div>
      <div data-reveal>
        <OutputCard state={state} send={send} />
      </div>
    </div>
  );
}

function SyncSummary({ speakers }: { speakers: Speaker[] }) {
  const worst = Math.max(0, ...speakers.filter((s) => s.playout.locked).map((s) => Math.abs(s.playout.errorMs)));
  const allLocked = speakers.length > 1 && speakers.every((s) => s.playout.locked);
  const [label, tone]: [string, Tone] =
    speakers.length < 2 ? ["One speaker", "neutral"]
      : !allLocked ? ["Locking…", "warning"]
        : worst < 1 ? [`${speakers.length} speakers in sync`, "success"]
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
        <p className="text-right whitespace-nowrap">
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

function SpeakerCard({ speaker, leader, send }: { speaker: Speaker; leader: boolean; send: Send }) {
  const { id, playout: p, clock: c, target } = speaker;
  const level = useDraft(speaker.level, { onChange: (value) => send({ cmd: "speakerLevel", speaker: id, value }) });
  const [kind, Icon] = kinds[speaker.kind];
  const [badge, tone]: [string, Tone] = !speaker.connected
    ? ["Not connected", "neutral"]
    : !p.locked
      ? ["Waiting", "warning"]
      : [`${p.errorMs.toFixed(2)} ms`, Math.abs(p.errorMs) < 1 ? "success" : "destructive"];

  return (
    <Card role="group" aria-label={`Speaker ${id}`}>
      <div className="flex items-start gap-3">
        <span className="grid size-10 shrink-0 place-items-center rounded-lg bg-muted text-base font-semibold">{id}</span>
        <div className="flex min-w-0 flex-1 flex-col gap-0.5">
          <CardTitle className="truncate">{speaker.removable ? speaker.device : speaker.name}</CardTitle>
          <p className="flex min-w-0 items-center gap-1.5 text-xs text-muted-foreground">
            <Icon aria-hidden className="size-3.5 shrink-0" />
            <span className="truncate">{speaker.removable ? `${kind} on ${speaker.name}` : leader ? "Leader" : kind}</span>
          </p>
        </div>
        <StatusBadge tone={tone} mono={speaker.connected && p.locked}>
          <span className="sr-only">Sync error </span>{badge}
        </StatusBadge>
      </div>

      <label className="flex flex-col gap-2">
        <span className="font-medium">Plays</span>
        <Select
          value={speaker.chosenRole ?? ""}
          onChange={(event) => send({ cmd: "speakerRole", speaker: id, text: event.target.value || undefined })}
        >
          <option value="">Automatic{speaker.chosenRole || !speaker.connected ? "" : ` · ${roleNames[target.role]}`}</option>
          {roleGroups.map(([label, roles]) => (
            <optgroup key={label} label={label}>
              {roles.map((role) => <option key={role} value={role}>{roleNames[role]}</option>)}
            </optgroup>
          ))}
        </Select>
      </label>
      {speaker.chosenRole === "band" ? <BandField speaker={speaker} send={send} /> : null}
      {speaker.chosenRole === "effects" || (!speaker.chosenRole && target.role === "effects") ? (
        <p className="-mt-2 text-xs text-pretty text-muted-foreground">
          Plays only sudden sounds such as hits, clicks and explosions, like the speaker in a game controller.
        </p>
      ) : null}
      <Field label="Level" value={`${Math.round(level.value[0] * 100)}%`}>
        <Slider min={0} max={1} step={0.01} labels={[`Level of speaker ${id}`]} {...level} />
      </Field>

      <Collapsible.Root>
        <Collapsible.Content className="flex flex-col gap-4 pb-3 data-[state=closed]:animate-out data-[state=closed]:fade-out-0 data-[state=open]:animate-in data-[state=open]:fade-in-0">
          <TimingField speaker={speaker} send={send} />
          <div className="flex flex-wrap gap-2">
            <Button variant="outline" className="h-11 flex-1 gap-2 px-3" disabled={!speaker.connected} onClick={() => send({ cmd: "identify", speaker: id })}>
              <AudioLines aria-hidden />
              Play a chirp
            </Button>
            {speaker.removable ? (
              <Button variant="outline" className="h-11 flex-1 gap-2 px-3" onClick={() => send({ cmd: "removeSpeaker", speaker: id })}>
                <Trash2 aria-hidden />
                Stop using it
              </Button>
            ) : null}
          </div>
          <dl className="grid grid-cols-2 gap-3 border-t pt-4 sm:grid-cols-3">
            <Stat label="Buffer" value={fixed(p.bufferMs, 0, "ms")} />
            <Stat label="Underruns" value={p.underruns} />
            <Stat label="Resyncs" value={p.resyncs} />
            {!leader && <Stat label="Clock jitter" value={fixed(c.jitterMs, 3, "ms")} tone={c.jitterMs > 0.5 && "warning"} />}
            {!leader && <Stat label="Round trip" value={fixed(c.rttMs, 1, "ms")} />}
            {!leader && <Stat label="Clock skew" value={fixed(c.skewPpm, 1, "ppm")} />}
            <Stat label="Drift correction" value={fixed(p.ratioPpm, 0, "ppm")} />
            <Stat label="Output latency" value={fixed(p.outputLatencyMs, 1, "ms")} />
            <Stat label="Spatial delay" value={fixed(p.delayMs, 2, "ms")} />
            {speaker.device && !speaker.removable ? <Stat label="Output" value={speaker.device} /> : null}
          </dl>
        </Collapsible.Content>
        <Collapsible.Trigger asChild>
          <Button variant="ghost" className="group -mx-2 -my-1 h-9 gap-1 rounded-md px-2 text-[0.8rem] text-muted-foreground">
            <span className="group-data-[state=open]:hidden">Timing and details</span>
            <span className="hidden group-data-[state=open]:inline">Less</span>
            <ChevronDown aria-hidden className="size-3.5 transition-transform group-data-[state=open]:rotate-180" />
          </Button>
        </Collapsible.Trigger>
      </Collapsible.Root>
    </Card>
  );
}

// Pitch is heard on a logarithmic scale, so the range slider uses one too.
const toHz = (position: number) => Number((20 * 1000 ** position).toPrecision(2));
const toPosition = (hz: number) => Math.log(hz / 20) / Math.log(1000);
const hertz = (hz: number) => (hz < 1000 ? `${hz} Hz` : `${hz / 1000} kHz`);

function BandField({ speaker, send }: { speaker: Speaker; send: Send }) {
  const setBand = (band: number[]) => send({ cmd: "speakerBand", speaker: speaker.id, band });
  const range = useDraft(speaker.band.map(toPosition), { onChange: (_, values) => setBand(values.map(toHz)), every: 150 });
  const [low, high] = range.value.map(toHz);

  return (
    <Field label="Frequencies" value={`${hertz(low)} – ${hertz(high)}`}>
      <Slider min={0} max={1} step={0.01} minStepsBetweenThumbs={10} labels={["Lowest frequency", "Highest frequency"]} {...range} />
      <div className="grid grid-cols-3 gap-2">
        {bandPresets.map(([label, band]) => (
          <Button
            key={label}
            variant="outline"
            className="h-9 aria-pressed:border-foreground/40 aria-pressed:bg-muted"
            aria-pressed={band[0] === speaker.band[0] && band[1] === speaker.band[1]}
            onClick={() => setBand(band)}
          >
            {label}
          </Button>
        ))}
      </div>
    </Field>
  );
}

function TimingField({ speaker, send }: { speaker: Speaker; send: Send }) {
  const { id, trimMs } = speaker;
  const set = (value: number) => {
    if (Number.isFinite(value)) send({ cmd: "speakerTrim", speaker: id, value });
  };

  return (
    <div className="flex flex-col gap-2">
      <div className="flex items-center justify-between gap-3">
        <label htmlFor={`trim-${id}`} className="font-medium">Timing</label>
        <div className="flex items-center gap-1.5">
          <Button variant="outline" className="size-11" aria-label="1 ms less" onClick={() => set(trimMs - 1)}><Minus aria-hidden /></Button>
          <input
            id={`trim-${id}`}
            key={trimMs}
            type="number"
            step={0.1}
            inputMode="decimal"
            defaultValue={trimMs.toFixed(1)}
            onBlur={(event) => event.target.value !== trimMs.toFixed(1) && set(event.target.valueAsNumber)}
            onKeyDown={(event) => event.key === "Enter" && event.currentTarget.blur()}
            className="num h-11 w-20 rounded-lg border border-input bg-background text-center text-base outline-none focus-visible:border-ring focus-visible:ring-3 focus-visible:ring-ring/50 sm:text-sm"
          />
          <Button variant="outline" className="size-11" aria-label="1 ms more" onClick={() => set(trimMs + 1)}><Plus aria-hidden /></Button>
          <span className="text-muted-foreground">ms</span>
        </div>
      </div>
      <p className="text-xs text-pretty text-muted-foreground">
        Raise it when this speaker is late, lower it when it’s early. Calibrating sets it for you.
      </p>
    </div>
  );
}

function AddCard({ state, send }: { state: UIState; send: Send }) {
  const address = state.addresses[0] && `${state.addresses[0]}/speaker`.replace("http://", "");

  return (
    <Card className="gap-5">
      <CardTitle>Add a speaker</CardTitle>
      {state.availableOutputs.length > 0 ? (
        <ul className="flex flex-col gap-2">
          {state.availableOutputs.map(({ host, hostName, device }) => {
            const [kind, Icon] = kinds[device.kind];
            return (
              <li key={host + device.uid} className="flex items-center gap-3">
                <span className="grid size-10 shrink-0 place-items-center rounded-lg bg-muted"><Icon aria-hidden className="size-[18px]" /></span>
                <div className="min-w-0 flex-1">
                  <p className="truncate font-medium">{device.name}</p>
                  <p className="truncate text-xs text-muted-foreground">{kind} on {hostName}</p>
                </div>
                <Button variant="outline" className="h-11 px-4" aria-label={`Add ${device.name}`} onClick={() => send({ cmd: "addOutput", host, device: device.uid })}>
                  Add
                </Button>
              </li>
            );
          })}
        </ul>
      ) : null}
      <AddMethod title="TV or soundbar">
        Connect it to any of your Macs with HDMI, USB or Bluetooth and it shows up here. A TV with a web browser also works like a phone.
      </AddMethod>
      <div className="flex flex-col gap-2">
        <div className="flex items-start gap-4">
          <AddMethod title="Phone, tablet or TV browser">
            Scan the code, or type this address on the device, then press Start. Keep the page open while it plays.
          </AddMethod>
          <img src="/api/speaker-qr.png" alt={`QR code for ${address}`} className="size-24 shrink-0 rounded-lg bg-white p-1 [image-rendering:pixelated]" />
        </div>
        <a href="/speaker" className="num font-medium break-all underline underline-offset-4">{address}</a>
      </div>
      <AddMethod title="iPhone app">Open its Speaker tab and tap Start. It keeps playing with the screen locked.</AddMethod>
      <AddMethod title="Another Mac">
        Open SyncSpeaker there and choose Follower. It finds {state.leaderName} on its own. Seven speakers make 7.1 surround.
      </AddMethod>
    </Card>
  );
}

function AddMethod({ title, children }: { title: string; children: ReactNode }) {
  return (
    <div className="min-w-0 flex-1">
      <p className="font-medium">{title}</p>
      <div className="mt-0.5 text-pretty text-muted-foreground">{children}</div>
    </div>
  );
}

function CalibrationCard({ state, send }: { state: UIState; send: Send }) {
  const { status, message } = state.calibration;
  const running = status === "running";
  const ready = state.speakers.filter((s) => s.connected).length > 1;

  return (
    <Card>
      <div className="flex flex-col gap-1">
        <CardTitle>Calibrate sync</CardTitle>
        <div className="text-pretty text-muted-foreground">
          Each speaker chirps in turn while the Macs listen, which finds delays that TVs, soundbars and Bluetooth don’t report.
          Do it in a quiet room, and again when you add a speaker. Placing TVs and phones in the iPhone app first makes it more exact.
        </div>
      </div>
      {message ? (
        <p role="status" className={cn("whitespace-pre-line", status === "failed" ? "text-destructive" : "text-muted-foreground")}>{message}</p>
      ) : null}
      <Button className="h-11 gap-2 self-start px-6" disabled={running || !ready} onClick={() => send({ cmd: "calibrateSync" })}>
        {running ? <PulseBars /> : null}
        {running ? "Listening…" : "Calibrate"}
      </Button>
      {!ready ? <p className="text-xs text-muted-foreground">Needs at least two speakers.</p> : null}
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
  // The chosen one stays listed while it is unplugged.
  const inputs = [...(state.inputs ?? [])];
  if (state.input && !inputs.some((input) => input.uid === state.input?.uid)) inputs.push(state.input);
  const captureTone = capture.error ? "text-destructive" : "text-muted-foreground";

  return (
    <Card>
      <CardTitle>Output</CardTitle>
      <div className="flex flex-col gap-5">
        <Field
          label="Playout latency"
          value={`${Math.round(latency.value[0])} ms`}
          hint={state.effectiveLatencyMs > state.playoutLatencyMs
            ? `Using ${Math.round(state.effectiveLatencyMs)} ms, because the slowest speaker needs that long.`
            : "Higher survives weaker Wi-Fi. Changing it briefly re-syncs playback."}
        >
          <Slider min={state.input ? 40 : 80} max={800} step={10} labels={["Playout latency"]} {...latency} />
        </Field>
        {music.running && music.volume != null ? (
          <Field label="Music.app volume" value={Math.round(musicVolume.value[0])}>
            <Slider min={0} max={100} step={1} labels={["Music.app volume"]} {...musicVolume} />
          </Field>
        ) : null}
        <div className="h-px bg-border" />
        <div className="flex flex-col gap-2">
          <div className="flex items-baseline justify-between gap-3">
            <span id="source" className="font-medium">Sound from</span>
            <span className={cn("num text-xs", captureTone)}>
              {capture.error ? "Error" : capture.active ? `${capture.channels > 2 ? "7.1 · " : ""}${fixed(capture.sampleRate / 1000, 1, "kHz")} · ${fixed(capture.levelDb, 0, "dBFS")}` : "Off"}
            </span>
          </div>
          <Select
            aria-labelledby="source"
            value={state.input?.uid ?? ""}
            onChange={(event) => send({ cmd: "soundInput", device: event.target.value || undefined })}
          >
            <option value="">What {state.leaderName} plays</option>
            {inputs.map((input) => <option key={input.uid} value={input.uid}>{input.name}</option>)}
          </Select>
          <LevelMeter db={capture.active ? capture.levelDb : -120} />
          <p className={cn("text-xs", captureTone)}>
            {capture.error ?? (capture.dropped > 0 ? `${capture.dropped} blocks dropped`
              : state.input ? `Played as soon as the speakers can, about ${Math.round(state.effectiveLatencyMs)} ms after it comes in.`
                : "For a console or a TV’s own apps, connect them with a USB sound adapter or HDMI capture card and pick it here.")}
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
