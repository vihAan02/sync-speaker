import { animate, createAnimatable, createSpring, stagger, utils, type AnimatableObject, type AnimationParams } from "animejs";
import { cn } from "cn";
import { useEffect, useLayoutEffect, useRef } from "react";
import { clamp } from "./format";

const reducedQuery = matchMedia("(prefers-reduced-motion: reduce)");

/** True when the viewer asked for less motion. Read at call time so a settings change applies to the next animation. */
export const reducedMotion = () => reducedQuery.matches;

/** Duration that collapses to 0 under reduced motion. */
export const ms = (duration: number) => (reducedMotion() ? 0 : duration);

/** Rises the `[data-reveal]` children of the returned ref into place when the view appears. */
export function useReveal<T extends HTMLElement>() {
  const root = useRef<T>(null);
  useLayoutEffect(() => {
    const targets = root.current!.querySelectorAll<HTMLElement>("[data-reveal]");
    if (reducedMotion()) return void utils.set(targets, { opacity: 1, translateY: 0 });
    // Hide first so later items in the stagger don't show at rest for a frame before their delay starts.
    utils.set(targets, { opacity: 0, translateY: 6 });
    const animation = animate(targets, { opacity: 1, translateY: 0, duration: 280, delay: stagger(40), ease: "outCubic" });
    return () => void animation.revert();
  }, []);
  return root;
}

const pressSpring = createSpring({ stiffness: 420, damping: 16 });

/** Spring press feedback, as props for a button: squeeze on pointer down, spring back on release. */
export function usePressSpring() {
  const ref = useRef<HTMLButtonElement>(null);
  const to = (target: AnimationParams) => () => {
    if (!reducedMotion()) animate(ref.current!, target);
  };
  const release = to({ scale: 1, ease: pressSpring });
  return {
    ref,
    onPointerDown: to({ scale: 0.92, duration: 110, ease: "outQuad" }),
    onPointerUp: release,
    onPointerLeave: release,
    onPointerCancel: release,
  };
}

/** Horizontal meter for a dBFS level (60 dB window); follows 5 Hz updates with a short glide instead of jumping. */
export function LevelMeter({ db, className }: { db: number; className?: string }) {
  const bar = useRef<HTMLDivElement>(null);
  const meter = useRef<AnimatableObject | null>(null);

  useEffect(() => {
    meter.current = createAnimatable(bar.current!, { scaleX: 180, ease: "linear" });
    return () => void meter.current?.revert();
  }, []);

  useEffect(() => {
    meter.current?.scaleX(clamp((db + 60) / 60, 0, 1), ms(180));
  }, [db]);

  return (
    <div aria-hidden className={cn("h-1 overflow-hidden rounded-full bg-foreground/10", className)}>
      <div ref={bar} className="h-full w-full origin-left rounded-full bg-foreground" style={{ transform: "scaleX(0)" }} />
    </div>
  );
}

/** Three bars that pulse while something is listening or measuring. Static under reduced motion. */
export function PulseBars() {
  const root = useRef<HTMLSpanElement>(null);

  useEffect(() => {
    if (reducedMotion()) return;
    const animation = animate(root.current!.children, {
      scaleY: [0.35, 1],
      duration: 450,
      delay: stagger(120),
      alternate: true,
      loop: true,
      ease: "inOutSine",
    });
    return () => void animation.revert();
  }, []);

  return (
    <span ref={root} aria-hidden className="inline-flex h-3.5 items-center gap-[3px]">
      {[0, 1, 2].map((i) => (
        <span key={i} className="h-full w-[3px] rounded-full bg-current" />
      ))}
    </span>
  );
}
