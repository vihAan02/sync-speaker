import { cn } from "cn";
import { ChevronDown } from "lucide-react";
import { Slider as RadixSlider } from "radix-ui";
import type { ComponentProps, ReactNode } from "react";

const buttonVariants = {
  primary: "bg-primary text-primary-foreground hover:bg-primary/80",
  outline: "border-border bg-background hover:bg-muted hover:text-foreground dark:border-input dark:bg-input/30 dark:hover:bg-input/50",
  ghost: "hover:bg-muted hover:text-foreground aria-expanded:bg-muted aria-expanded:text-foreground dark:hover:bg-muted/50",
};

export function Button({ variant = "primary", className, ...props }: ComponentProps<"button"> & { variant?: keyof typeof buttonVariants }) {
  return (
    <button
      className={cn(
        "inline-flex shrink-0 items-center justify-center rounded-lg border border-transparent bg-clip-padding text-sm font-medium whitespace-nowrap transition-all outline-none select-none focus-visible:border-ring focus-visible:ring-3 focus-visible:ring-ring/50 active:translate-y-px disabled:pointer-events-none disabled:opacity-50 [&_svg]:pointer-events-none [&_svg]:shrink-0 [&_svg:not([class*='size-'])]:size-4",
        buttonVariants[variant],
        className,
      )}
      {...props}
    />
  );
}

export function Card({ className, ...props }: ComponentProps<"div">) {
  return (
    <div
      className={cn("flex flex-col gap-4 overflow-hidden rounded-xl bg-card p-4 text-sm shadow-card ring-1 ring-foreground/10", className)}
      {...props}
    />
  );
}

export function CardTitle({ className, ...props }: ComponentProps<"div">) {
  return <div className={cn("text-base leading-snug font-semibold tracking-tight", className)} {...props} />;
}

export function Skeleton({ className }: { className: string }) {
  return <div className={cn("animate-pulse rounded-md bg-muted", className)} />;
}

/** One thumb per value. `labels` names them when there are several. */
export function Slider({ labels = [], ...props }: ComponentProps<typeof RadixSlider.Root> & { labels?: string[] }) {
  return (
    <RadixSlider.Root className="relative flex w-full touch-none items-center select-none" {...props}>
      <RadixSlider.Track className="relative h-1.5 w-full grow overflow-hidden rounded-full bg-foreground/12">
        <RadixSlider.Range className="absolute h-full bg-primary select-none" />
      </RadixSlider.Track>
      {(props.value ?? [0]).map((_, i) => (
        <RadixSlider.Thumb
          key={i}
          aria-label={labels[i]}
          className="relative block size-4 shrink-0 rounded-full border border-foreground/20 bg-white shadow-sm ring-ring/40 transition-[color,box-shadow] select-none after:absolute after:-inset-3.5 hover:ring-4 focus-visible:ring-4 focus-visible:outline-hidden active:ring-4"
        />
      ))}
    </RadixSlider.Root>
  );
}

/** The device's own menu, so that it also works on a TV or an old phone. */
export function Select({ className, ...props }: ComponentProps<"select">) {
  return (
    <span className="relative block">
      <select
        className={cn(
          "h-11 w-full appearance-none truncate rounded-lg border border-input bg-background pr-9 pl-3 text-base font-medium transition-colors outline-none focus-visible:border-ring focus-visible:ring-3 focus-visible:ring-ring/50 sm:text-sm dark:bg-input/30",
          className,
        )}
        {...props}
      />
      <ChevronDown aria-hidden className="pointer-events-none absolute top-1/2 right-3 size-4 -translate-y-1/2 text-muted-foreground" />
    </span>
  );
}

export type Tone = "success" | "warning" | "destructive" | "neutral";

/** Background for a status dot. */
export const toneDot: Record<Tone, string> = {
  success: "bg-success",
  warning: "bg-warning",
  destructive: "bg-destructive",
  neutral: "bg-muted-foreground",
};

export const toneText: Record<Tone, string> = {
  success: "text-success",
  warning: "text-warning",
  destructive: "text-destructive",
  neutral: "text-muted-foreground",
};

/** Outline pill with a colored dot. The label always says the state, so color is never the only cue. */
export function StatusBadge({ tone, mono, children }: { tone: Tone; mono?: boolean; children: ReactNode }) {
  return (
    <span
      className={cn(
        "inline-flex h-6 w-fit shrink-0 items-center justify-center gap-1.5 overflow-hidden rounded-full border bg-card px-2.5 text-xs font-medium whitespace-nowrap transition-all",
        toneText[tone],
        mono && "num",
      )}
    >
      <span aria-hidden className={cn("size-1.5 rounded-full", toneDot[tone])} />
      {children}
    </span>
  );
}
