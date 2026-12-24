// Mirrors Sources/SyncSpeaker/Protocol/UIState.swift (Swift Codable JSON).
import type { Role } from "./roles";

/** A speaker's letter. */
export type SpeakerID = string;

export type SpeakerKind = "mac" | "phone" | "tablet" | "computer" | "tv" | "speaker";

export interface Point {
  x: number;
  z: number;
}

export interface Speaker {
  id: SpeakerID;
  /** The Mac, phone or TV it belongs to. */
  name: string;
  /** The output it plays on, such as "LG TV". */
  device?: string;
  kind: SpeakerKind;
  /** False for an added output that isn't available right now. */
  connected: boolean;
  /** An output added to a Mac, which can be removed again. */
  removable: boolean;
  /** Picked by the user; missing lets the layout decide. */
  chosenRole?: Role;
  /** Frequency range in Hz for the "band" role. */
  band: number[];
  level: number;
  trimMs: number;
  clock: { offsetMs: number; jitterMs: number; rttMs: number; skewPpm: number; samples: number };
  playout: {
    locked: boolean;
    errorMs: number;
    ratioPpm: number;
    bufferMs: number;
    delayMs: number;
    gain: number;
    peakDb: number;
    underruns: number;
    resyncs: number;
    outputLatencyMs: number;
    trimMs: number;
  };
  target: { role: Role; delaySeconds: number; gain: number };
}

export interface UIState {
  leaderName: string;
  /** Where other devices reach this page, best address first. */
  addresses: string[];
  speakers: Speaker[];
  /** TVs, soundbars and other outputs of connected Macs that aren't in use yet. */
  availableOutputs: { host: string; hostName: string; device: { uid: string; name: string; kind: SpeakerKind } }[];
  /** Connected devices whose SyncSpeaker is a different version. */
  outdated: string[];
  room: {
    speakers: Record<SpeakerID, Point>;
    listener?: Point;
    head?: Point;
    forward?: Point;
    locked: boolean;
    tracking: string;
    poseAgeMs?: number;
    anchored: boolean;
  };
  spatialMode: "off" | "sweetSpot";
  /** Whether speakers with a screen are showing the code that the iPhone app recognizes them by. */
  mapMode?: boolean;
  playoutLatencyMs: number;
  /** The latency in use: raised above the setting when a speaker needs longer. */
  effectiveLatencyMs: number;
  masterVolume: number;
  music: {
    running: boolean;
    state: string;
    name?: string;
    artist?: string;
    album?: string;
    duration?: number;
    position?: number;
    volume?: number;
  };
  /** The sound input being played; missing when it is what the Mac plays. */
  input?: SoundInput;
  inputs?: SoundInput[];
  capture: { active: boolean; sampleRate: number; channels: number; levelDb: number; dropped: number; error?: string };
  calibration: { status: string; message?: string };
}

/** Something that a console or TV can be plugged into. */
export interface SoundInput {
  uid: string;
  name: string;
}

export interface LibraryTrack {
  id: string;
  name: string;
  artist: string;
  album: string;
}

// Swift encodes enum cases with unlabeled associated values as {"case": {"_0": value}}.
export type UIReply =
  | { playlists: { _0: string[] } }
  | { searchResults: { query: string; tracks: LibraryTrack[] } }
  | { error: { _0: string } };

export interface UICommand {
  cmd: string;
  action?: string;
  value?: number;
  text?: string;
  speaker?: SpeakerID;
  band?: number[];
  /** For "addOutput". */
  host?: string;
  /** Also for "soundInput"; without it, what the Mac plays. */
  device?: string;
}

/** Sends a command to the leader. */
export type Send = (command: UICommand) => void;
