export function angleDelta(from: number, to: number) {
  return Math.atan2(Math.sin(to - from), Math.cos(to - from));
}

/** Frame-rate independent approach with a 20 ms half-life. */
export function poseBlend(seconds: number) {
  return 1 - 2 ** (-seconds / 0.02);
}
