// Mirrors Sources/SyncSpeaker/Protocol/UIState.swift (Swift Codable JSON).

export type SpeakerID = "A" | "B";

export interface Point {
  x: number;
  z: number;
}

export interface NodeState {
  speaker: SpeakerID;
  name: string;
  role: "leader" | "follower";
  connected: boolean;
  clock: { offsetMs: number; jitterMs: number; rttMs: number; skewPpm: number; samples: number };
  playout: {
    locked: boolean;
    errorMs: number;
    ratioPpm: number;
    bufferMs: number;
    delayMs: number;
    gain: number;
    mixL: number;
    mixR: number;
    peakDb: number;
    underruns: number;
    resyncs: number;
    outputLatencyMs: number;
    trimMs: number;
  };
  target: { delaySeconds: number; gain: number; channel: "L" | "R" | "mono" };
}

export interface UIState {
  leaderName: string;
  nodes: NodeState[];
  room: {
    speakers: Partial<Record<SpeakerID, Point>>;
    listener?: Point;
    head?: Point;
    forward?: Point;
    locked: boolean;
    tracking: string;
    poseAgeMs?: number;
    anchored: boolean;
  };
  spatialMode: "off" | "sweetSpot";
  playoutLatencyMs: number;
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
  capture: { active: boolean; sampleRate: number; levelDb: number; dropped: number; error?: string };
  calibration: { status: string; message?: string; baselineMeters?: number; residualMs?: number };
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
}

/** Sends a command to the leader. */
export type Send = (command: UICommand) => void;
