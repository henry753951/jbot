/** Whole seconds from `nowMs` until `startAtMs`, rounded up and never negative. */
export function secondsUntil(startAtMs: number, nowMs: number): number {
  return Math.max(0, Math.ceil((startAtMs - nowMs) / 1000));
}

/** "m:ss" */
export function formatCountdown(seconds: number): string {
  const minutes = Math.floor(seconds / 60);
  return `${String(minutes)}:${String(seconds % 60).padStart(2, "0")}`;
}
