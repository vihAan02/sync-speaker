// Mirrors SpeakerRole in Sources/SyncSpeaker/Protocol/Speakers.swift.

export const roleNames = {
  stereo: "Everything (stereo)",
  mono: "Everything (mono)",
  left: "Front left",
  right: "Front right",
  center: "Center",
  sideLeft: "Side left",
  sideRight: "Side right",
  backLeft: "Back left",
  backRight: "Back right",
  subwoofer: "Bass only",
  effects: "Sound effects only",
  band: "Chosen frequencies",
};

export type Role = keyof typeof roleNames;

/** For the room map. */
export const roleCodes: Record<Role, string> = {
  stereo: "L+R",
  mono: "Mono",
  left: "L",
  right: "R",
  center: "C",
  sideLeft: "SL",
  sideRight: "SR",
  backLeft: "BL",
  backRight: "BR",
  subwoofer: "Bass",
  effects: "FX",
  band: "Band",
};
