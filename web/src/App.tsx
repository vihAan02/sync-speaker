import { animate } from "animejs";
import { cn } from "cn";
import { AudioLines, Map as MapIcon, OctagonX, Play, WifiOff } from "lucide-react";
import { Tabs } from "radix-ui";
import { useEffect, useLayoutEffect, useRef, useState, type CSSProperties } from "react";
import { Toaster } from "sonner";
import { useLeader, type ConnectionStatus } from "./leader";
import { LibrarySheet } from "./library-sheet";
import { ms } from "./motion";
import { PlayView } from "./play-view";
import { RoomView } from "./room-view";
import { SpeakersView } from "./speakers-view";
import { Skeleton, StatusBadge, type Tone } from "./ui";

/** The iPhone app shows this page above its own tab bar, so there the sections sit at the top instead of stacking two bars. */
const inApp = navigator.userAgent.includes("SyncSpeakerApp");

const TABS = [
  { value: "play", label: "Play", icon: Play },
  { value: "room", label: "Room", icon: MapIcon },
  { value: "speakers", label: "Speakers", icon: AudioLines },
];

export function App() {
  const leader = useLeader();
  const { state, status, send } = leader;
  const [tab, setTab] = useState(() => TABS.find((t) => `#${t.value}` === location.hash)?.value ?? "play");
  const [libraryOpen, setLibraryOpen] = useState(false);

  useEffect(() => {
    history.replaceState(null, "", tab === "play" ? location.pathname : `#${tab}`);
  }, [tab]);

  return (
    <Tabs.Root value={tab} onValueChange={setTab} className="flex min-h-dvh flex-col">
      <header className="mx-auto flex w-full max-w-xl items-center justify-between gap-3 px-4 pt-[calc(env(safe-area-inset-top)+16px)] pb-4">
        <div className="flex min-w-0 items-center gap-2.5">
          <img src="/icon.png" alt="" className="size-10 shrink-0" />
          <div className="min-w-0">
            <h1 className="text-[15px] leading-5 font-semibold tracking-tight">SyncSpeaker</h1>
            <p className="truncate text-xs leading-4 text-muted-foreground">
              {!state ? "Finding the leader…" : status === "offline" ? `Reconnecting to ${state.leaderName}…` : state.leaderName}
            </p>
          </div>
        </div>
        <Connection status={status} />
      </header>
      {inApp ? <Sections tab={tab} /> : null}

      <main
        className={cn(
          "mx-auto w-full max-w-xl flex-1 px-4 pt-1 pb-8 text-sm transition-opacity",
          status === "offline" && "pointer-events-none opacity-50",
        )}
        aria-busy={!state}
      >
        {state ? (
          <>
            <Tabs.Content value="play" className="outline-none">
              <PlayView state={state} send={send} onOpenLibrary={() => setLibraryOpen(true)} />
            </Tabs.Content>
            <Tabs.Content value="room" className="outline-none">
              <RoomView state={state} send={send} />
            </Tabs.Content>
            <Tabs.Content value="speakers" className="outline-none">
              <SpeakersView state={state} send={send} />
            </Tabs.Content>
            <LibrarySheet open={libraryOpen} onOpenChange={setLibraryOpen} leader={leader} leaderName={state.leaderName} />
          </>
        ) : (
          <Loading offline={status === "offline"} />
        )}
      </main>

      {inApp ? null : <Sections tab={tab} />}
      <Toaster
        theme="light"
        position="top-center"
        offset={TOAST_OFFSET}
        mobileOffset={TOAST_OFFSET}
        icons={{ error: <OctagonX className="size-4" /> }}
        style={{
          "--normal-bg": "var(--card)",
          "--normal-text": "var(--foreground)",
          "--normal-border": "var(--border)",
          "--border-radius": "0.5rem",
        } as CSSProperties}
      />
    </Tabs.Root>
  );
}

/** Keeps messages below the notch. */
const TOAST_OFFSET = { top: "calc(env(safe-area-inset-top) + 8px)" };

/** Tab bar. It takes its own space, so it never covers the end of a page. The highlight slides to the active tab. */
function Sections({ tab }: { tab: string }) {
  const indicator = useRef<HTMLSpanElement>(null);
  const mounted = useRef(false);
  const index = TABS.findIndex((t) => t.value === tab);

  useLayoutEffect(() => {
    animate(indicator.current!, { translateX: `${index * 100}%`, duration: mounted.current ? ms(380) : 0, ease: "outExpo" });
    mounted.current = true;
  }, [index]);

  return (
    <nav
      aria-label="Sections"
      className={cn(
        "sticky z-40 px-4",
        inApp ? "top-0 mb-4 bg-background pb-2" : "bottom-0 border-t bg-card pt-1.5 pb-[calc(env(safe-area-inset-bottom)+6px)]",
      )}
    >
      <Tabs.List className={cn("relative mx-auto grid w-full max-w-xl grid-cols-3 rounded-xl p-1", inApp && "bg-muted")}>
        <span ref={indicator} aria-hidden className={cn("absolute inset-y-1 left-1 w-[calc((100%-0.5rem)/3)] rounded-lg", inApp ? "bg-card shadow-card" : "bg-muted")} />
        {TABS.map(({ value, label, icon: Icon }) => (
          <Tabs.Trigger
            key={value}
            value={value}
            className={cn(
              "relative z-10 inline-flex items-center justify-center rounded-lg font-medium whitespace-nowrap text-muted-foreground transition-colors outline-none hover:text-foreground focus-visible:ring-3 focus-visible:ring-ring/50 data-[state=active]:text-foreground",
              inApp ? "h-10 gap-2 text-sm" : "h-12 flex-col gap-0.5 text-[11px]",
            )}
          >
            <Icon aria-hidden className="size-[18px]" />
            {label}
          </Tabs.Trigger>
        ))}
      </Tabs.List>
    </nav>
  );
}

function Connection({ status }: { status: ConnectionStatus }) {
  const [label, tone] = ({
    live: ["Live", "success"],
    offline: ["Offline", "destructive"],
    connecting: ["Connecting", "neutral"],
  } satisfies Record<ConnectionStatus, [string, Tone]>)[status] as [string, Tone];
  return (
    <div role="status" aria-label={`Leader connection: ${label}`}>
      <StatusBadge tone={tone}>{label}</StatusBadge>
    </div>
  );
}

function Loading({ offline }: { offline: boolean }) {
  return (
    <div className="flex flex-col gap-6">
      <Skeleton className="aspect-[4/3] w-full rounded-xl sm:aspect-[16/9]" />
      <div className="space-y-2">
        <Skeleton className="h-3 w-20" />
        <Skeleton className="h-7 w-3/5" />
        <Skeleton className="h-4 w-2/5" />
      </div>
      {offline ? (
        <p className="flex items-center gap-2 text-muted-foreground">
          <WifiOff aria-hidden className="size-4" />
          Can’t reach the leader. Retrying…
        </p>
      ) : null}
    </div>
  );
}
