export function clamp(value: number, min: number, max: number) {
  return Math.min(max, Math.max(min, value));
}

export function clock(seconds: number) {
  const s = Math.max(0, Math.floor(seconds));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
}

export function fixed(value: number, digits: number, unit: string) {
  return `${value.toFixed(digits)} ${unit}`;
}

export function gainDb(gain: number) {
  const db = 20 * Math.log10(Math.max(gain, 1e-4));
  return `${db > -0.05 ? "0.0" : db.toFixed(1)} dB`;
}
