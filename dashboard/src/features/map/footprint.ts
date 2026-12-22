// A disk around the turn centre contains all four corners at every intermediate yaw.
export function cornerRadius(width: number, length: number, margin = 0) {
  return Math.hypot(width, length) / 2 + Math.max(0, margin);
}
