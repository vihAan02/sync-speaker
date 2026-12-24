import { animate, utils, type JSAnimation } from "animejs";
import { useEffect, useRef } from "react";
import { LevelMeter, ms, reducedMotion } from "./motion";

// The app icon's flat colors.
const COLORS = ["#8bd1fc", "#8ae5cb", "#2ea6f2", "#cfeafd", "#2abf95", "#cdf3e7"];

function seeded(text: string) {
  let h = 2166136261;
  for (let i = 0; i < text.length; i++) h = Math.imul(h ^ text.charCodeAt(i), 16777619);
  return () => {
    h = Math.imul(h ^ (h >>> 15), 2246822507);
    h = Math.imul(h ^ (h >>> 13), 3266489909);
    return ((h ^= h >>> 16) >>> 0) / 4294967296;
  };
}

/**
 * The Play screen's cover: overlapping flat discs arranged by the track, drifting while audio plays and holding still when
 * paused. There's no artwork in the leader's state, so this stands in for it.
 */
export function Cover({ seed, active, playing, levelDb }: { seed: string; active: boolean; playing: boolean; levelDb: number }) {
  const layer = useRef<HTMLDivElement>(null);
  const drifts = useRef<JSAnimation[]>([]);

  // Arrange the blobs for this track; glide there when the track changes.
  useEffect(() => {
    const rand = seeded(seed);
    const offset = Math.floor(rand() * COLORS.length);
    const anchors = layer.current!.querySelectorAll<HTMLElement>("[data-anchor]");
    anchors.forEach((anchor, i) => {
      const blob = anchor.firstElementChild as HTMLElement;
      blob.style.backgroundColor = COLORS[(offset + i) % COLORS.length];
      animate(anchor, {
        translateX: `${(rand() - 0.5) * 70}%`,
        translateY: `${(rand() - 0.5) * 50}%`,
        scale: 0.8 + rand() * 0.5,
        duration: ms(900),
        ease: "inOutQuad",
      });
    });
  }, [seed]);

  // Slow drift loops, created once and paused or resumed with playback.
  useEffect(() => {
    if (reducedMotion()) return;
    const blobs = layer.current!.querySelectorAll<HTMLElement>("[data-blob]");
    drifts.current = Array.from(blobs, (blob, i) =>
      animate(blob, {
        translateX: [`${-14 + i * 4}%`, `${14 - i * 3}%`],
        translateY: [`${10 - i * 5}%`, `${-10 + i * 2}%`],
        duration: 7000 + i * 1300,
        alternate: true,
        loop: true,
        ease: "inOutSine",
        autoplay: false,
      }),
    );
    return () => {
      drifts.current.forEach((d) => d.revert());
      drifts.current = [];
    };
  }, []);

  useEffect(() => {
    drifts.current.forEach((d) => (playing ? d.resume() : d.pause()));
  }, [playing]);

  useEffect(() => {
    const el = layer.current!;
    const to = { opacity: active ? 1 : 0.35, filter: active ? "saturate(1)" : "saturate(0)" };
    if (reducedMotion()) utils.set(el, to);
    else animate(el, { ...to, duration: 600, ease: "outQuad" });
  }, [active]);

  return (
    <div
      aria-hidden
      className="relative isolate aspect-[4/3] w-full overflow-hidden rounded-xl bg-card shadow-card ring-1 ring-foreground/10 sm:aspect-[16/9]"
    >
      <div ref={layer} className="absolute inset-0">
        {[0, 1, 2, 3].map((i) => (
          <div key={i} data-anchor className="absolute inset-0 grid place-items-center mix-blend-multiply will-change-transform">
            <div data-blob className="aspect-square h-[70%] rounded-full opacity-70 will-change-transform" />
          </div>
        ))}
      </div>
      <LevelMeter db={active ? levelDb : -120} className="absolute inset-x-4 bottom-4 h-[3px]" />
    </div>
  );
}
