import { animate, stagger } from "animejs";
import { ListMusic, Music2, Search, X } from "lucide-react";
import { Dialog } from "radix-ui";
import { useEffect, useRef, useState, type ReactNode } from "react";
import type { Leader } from "./leader";
import { reducedMotion } from "./motion";
import type { UICommand } from "./types";
import { Button, Skeleton } from "./ui";

const fade = "data-[state=open]:animate-in data-[state=open]:fade-in-0 data-[state=closed]:animate-out data-[state=closed]:fade-out-0";

export function LibrarySheet({ open, onOpenChange, leader, leaderName }: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  leader: Leader;
  leaderName: string;
}) {
  const { send, playlists, results, errors } = leader;
  const [pending, setPending] = useState<string>();

  // Music.app may have launched since we connected.
  useEffect(() => {
    if (open) send({ cmd: "playlists" });
  }, [open, send]);

  useEffect(() => {
    if (results?.query === pending) setPending(undefined);
  }, [results, pending]);

  useEffect(() => setPending(undefined), [errors]);

  useEffect(() => {
    if (!pending) return;
    const giveUp = setTimeout(() => setPending(undefined), 8000);
    return () => clearTimeout(giveUp);
  }, [pending]);

  const play = (command: UICommand) => {
    send(command);
    onOpenChange(false);
  };

  return (
    <Dialog.Root open={open} onOpenChange={onOpenChange}>
      <Dialog.Portal>
        <Dialog.Overlay className={`fixed inset-0 z-50 bg-black/10 duration-100 supports-backdrop-filter:backdrop-blur-xs ${fade}`} />
        <Dialog.Content
          className={`fixed inset-x-0 bottom-0 z-50 mx-auto flex max-h-[85dvh] w-full max-w-xl flex-col gap-3 rounded-t-2xl border-x border-t bg-card bg-clip-padding pb-[max(env(safe-area-inset-bottom),12px)] text-sm shadow-lg transition duration-200 ease-in-out data-[state=closed]:slide-out-to-bottom-10 data-[state=open]:slide-in-from-bottom-10 ${fade}`}
        >
          <div className="flex flex-col gap-0.5 px-5 pt-5">
            <Dialog.Title className="text-lg font-semibold tracking-tight">Library</Dialog.Title>
            <Dialog.Description className="text-muted-foreground">Music.app on {leaderName}</Dialog.Description>
          </div>

          <form
            role="search"
            className="relative px-5"
            onSubmit={(event) => {
              event.preventDefault();
              const query = new FormData(event.currentTarget).get("q")?.toString().trim();
              if (!query) return;
              setPending(query);
              send({ cmd: "search", text: query });
            }}
          >
            <Search aria-hidden className="pointer-events-none absolute top-1/2 left-8 size-4 -translate-y-1/2 text-muted-foreground" />
            <input
              name="q"
              type="search"
              enterKeyHint="search"
              autoComplete="off"
              aria-label="Search your library"
              placeholder="Songs, artists, albums"
              className="h-11 w-full min-w-0 rounded-lg border border-input py-1 pr-2.5 pl-9 text-base transition-colors outline-none placeholder:text-muted-foreground focus-visible:border-ring focus-visible:ring-3 focus-visible:ring-ring/50 dark:bg-input/30"
            />
          </form>

          <div className="min-h-0 flex-1 overflow-y-auto overscroll-contain px-3 pb-2">
            {pending ? (
              <Group title="Songs">
                {[0, 1, 2].map((i) => (
                  <li key={i} className="flex h-14 flex-col justify-center gap-1.5 px-2">
                    <Skeleton className="h-3.5 w-2/5" />
                    <Skeleton className="h-3 w-3/5" />
                  </li>
                ))}
              </Group>
            ) : results ? (
              <Group title={`Songs matching “${results.query}”`} animateKey={results}>
                {results.tracks.length === 0 ? <Note>No matches in your library.</Note> : null}
                {results.tracks.map((track) => (
                  <Row
                    key={track.id}
                    icon={<Music2 />}
                    title={track.name}
                    detail={[track.artist, track.album].filter(Boolean).join(" — ")}
                    onClick={() => play({ cmd: "playTrack", text: track.id })}
                  />
                ))}
              </Group>
            ) : null}

            <Group title="Playlists" animateKey={playlists}>
              {!playlists ? <Note>Loading…</Note> : playlists.length === 0 ? <Note>No playlists. Is Music.app running?</Note> : null}
              {playlists?.map((name) => (
                <Row key={name} icon={<ListMusic />} title={name} onClick={() => play({ cmd: "playPlaylist", text: name })} />
              ))}
            </Group>
          </div>

          <Dialog.Close asChild>
            <Button variant="ghost" className="absolute top-3 right-3 size-7 rounded-md">
              <X />
              <span className="sr-only">Close</span>
            </Button>
          </Dialog.Close>
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}

function Group({ title, animateKey, children }: { title: string; animateKey?: unknown; children: ReactNode }) {
  const list = useRef<HTMLUListElement>(null);

  useEffect(() => {
    if (!animateKey || reducedMotion()) return;
    const rows = Array.from(list.current!.children).slice(0, 12);
    const animation = animate(rows, { opacity: [0, 1], translateY: [4, 0], duration: 220, delay: stagger(25), ease: "outCubic" });
    return () => void animation.revert();
  }, [animateKey]);

  return (
    <section className="pt-3">
      <h3 className="eyebrow px-2 pb-1">{title}</h3>
      <ul ref={list}>{children}</ul>
    </section>
  );
}

function Note({ children }: { children: ReactNode }) {
  return <li className="px-2 py-3 text-muted-foreground">{children}</li>;
}

function Row({ icon, title, detail, onClick }: { icon: ReactNode; title: string; detail?: string; onClick: () => void }) {
  return (
    <li>
      <button
        type="button"
        onClick={onClick}
        className="flex min-h-12 w-full items-center gap-3 rounded-lg px-2 py-2 text-left transition-colors outline-none hover:bg-muted focus-visible:ring-3 focus-visible:ring-ring/50 [&_svg]:size-4 [&_svg]:shrink-0 [&_svg]:text-muted-foreground"
      >
        {icon}
        <span className="min-w-0 flex-1">
          <span className="block truncate font-medium">{title}</span>
          {detail ? <span className="block truncate text-xs text-muted-foreground">{detail}</span> : null}
        </span>
      </button>
    </li>
  );
}
