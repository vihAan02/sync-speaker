import { animate } from "animejs";
import { cn } from "cn";
import { AlertCircle, Pause, Play, Search, SkipBack, SkipForward, Volume1, Volume2 } from "lucide-react";
import { useEffect, useRef } from "react";
import { Cover } from "./cover";
import { clamp, clock } from "./format";
import { ms, usePressSpring, useReveal } from "./motion";
import type { Send, UIState } from "./types";
import { Button, Slider } from "./ui";
import { useDraft } from "./use-draft";

export function PlayView({ state, send, onOpenLibrary }: { state: UIState; send: Send; onOpenLibrary: () => void }) {
  const root = useReveal<HTMLDivElement>();
  const press = usePressSpring();
  const volume = useDraft(state.masterVolume, { onChange: (value) => send({ cmd: "masterVolume", value }) });

  const { music, capture, input } = state;
  // With a sound input, the speakers play a console or TV instead of Music.app.
  const hasTrack = !input && music.running && !!music.name;
  const streaming = capture.active && capture.levelDb > -55;
  const musicPlaying = hasTrack && music.state === "playing";
  const title = hasTrack ? music.name! : input ? input.name : streaming ? "Streaming audio" : "Nothing playing";
  const subtitle = hasTrack
    ? [music.artist, music.album].filter(Boolean).join(" — ")
    : input
      ? `Sound input of ${state.leaderName}`
      : streaming
        ? `AirPlay or system audio on ${state.leaderName}`
        : `AirPlay to ${state.leaderName}, or pick something from your library.`;
  const status = musicPlaying ? "Now playing" : hasTrack ? "Paused" : streaming ? "Live input" : "Idle";

  return (
    <div ref={root} className="flex flex-col gap-6">
      <div data-reveal>
        <Cover seed={title} active={hasTrack || streaming} playing={musicPlaying || streaming} levelDb={capture.levelDb} />
      </div>

      <section data-reveal aria-label="Now playing" className="-mt-1 flex flex-col gap-1">
        <p className="eyebrow">{status}</p>
        <h2 className="truncate text-2xl leading-8 font-semibold tracking-tight">{title}</h2>
        <p className={cn("text-muted-foreground", hasTrack ? "truncate" : "text-pretty")}>{subtitle}</p>
      </section>

      {hasTrack && music.duration ? (
        <div data-reveal>
          <Progress position={music.position ?? 0} duration={music.duration} playing={musicPlaying} />
        </div>
      ) : null}

      {!input ? (
        <div data-reveal className="flex items-center justify-center gap-5">
          <Button
            variant="ghost"
            className="size-12 rounded-full"
            aria-label="Previous track"
            onClick={() => send({ cmd: "music", action: "previous" })}
          >
            <SkipBack fill="currentColor" className="size-5" />
          </Button>
          <Button
            className="size-16 rounded-full transition-colors active:translate-y-0"
            aria-label={musicPlaying ? "Pause" : "Play"}
            onClick={() => send({ cmd: "music", action: "playpause" })}
            {...press}
          >
            {musicPlaying ? <Pause fill="currentColor" className="size-6" /> : <Play fill="currentColor" className="size-6 translate-x-0.5" />}
          </Button>
          <Button
            variant="ghost"
            className="size-12 rounded-full"
            aria-label="Next track"
            onClick={() => send({ cmd: "music", action: "next" })}
          >
            <SkipForward fill="currentColor" className="size-5" />
          </Button>
        </div>
      ) : null}

      <div data-reveal className="flex items-center gap-3 text-muted-foreground">
        <Volume1 aria-hidden className="size-4 shrink-0" />
        <Slider min={0} max={1} step={0.01} labels={["Speaker volume"]} {...volume} />
        <Volume2 aria-hidden className="size-4 shrink-0" />
        <span className="num w-8 text-right text-xs">{Math.round(volume.value[0] * 100)}</span>
      </div>

      {!input ? (
        <Button
          data-reveal
          variant="outline"
          className="h-11 justify-start gap-2.5 px-3 text-muted-foreground shadow-card"
          onClick={onOpenLibrary}
        >
          <Search aria-hidden />
          <span className="flex-1 text-left">Search library and playlists</span>
        </Button>
      ) : null}

      {capture.error ? (
        <div data-reveal role="alert" className="grid grid-cols-[auto_1fr] gap-x-2 gap-y-0.5 rounded-lg border bg-card px-2.5 py-2 text-destructive">
          <AlertCircle aria-hidden className="row-span-2 size-4 translate-y-0.5" />
          <div className="font-medium">Capture stopped</div>
          <div className="text-balance text-destructive/90 md:text-pretty">{capture.error}</div>
        </div>
      ) : null}
    </div>
  );
}

/** Track position. The leader polls Music.app once a second, so the bar glides linearly between polls. */
function Progress({ position, duration, playing }: { position: number; duration: number; playing: boolean }) {
  const bar = useRef<HTMLDivElement>(null);
  const last = useRef<number>(undefined);

  useEffect(() => {
    // Seeks, track changes and pauses snap; steady playback glides over the next poll interval.
    const step = position - (last.current ?? Infinity);
    last.current = position;
    animate(bar.current!, {
      scaleX: clamp(position / duration, 0, 1),
      ...(playing && step >= 0 && step < 2.5 ? { duration: ms(1000), ease: "linear" } : { duration: ms(160), ease: "outQuad" }),
    });
  }, [position, duration, playing]);

  return (
    <div className="flex flex-col gap-2">
      <div
        role="progressbar"
        aria-label="Track position"
        aria-valuemin={0}
        aria-valuemax={Math.round(duration)}
        aria-valuenow={Math.round(position)}
        aria-valuetext={`${clock(position)} of ${clock(duration)}`}
        className="h-1 overflow-hidden rounded-full bg-foreground/10"
      >
        <div ref={bar} className="h-full w-full origin-left rounded-full bg-foreground" style={{ transform: "scaleX(0)" }} />
      </div>
      <div className="num flex justify-between text-[11px] text-muted-foreground">
        <span>{clock(position)}</span>
        <span>-{clock(duration - position)}</span>
      </div>
    </div>
  );
}
