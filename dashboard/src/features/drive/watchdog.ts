import type { DriveState } from "../../gen/proto/jbot/v1/drive_pb";

function isTurning(state: DriveState | undefined): boolean {
  return (state?.applied?.left ?? 0) !== 0 || (state?.applied?.right ?? 0) !== 0;
}

/**
 * Whether the robot's watchdog, rather than a stop command, ended the last
 * motion. The robot arms its watchdog on every command, the closing zero
 * twist included, and reports `timed_out` when it expires even though the
 * motors were already stopped; that timeout stopped nothing. So a timeout
 * counts only when the wheels were turning just before it, and the verdict
 * holds until the next command is applied.
 */
export function watchdogStoppedMotion(
  previous: DriveState | undefined,
  next: DriveState | undefined,
  wasStopped: boolean,
): boolean {
  if (next?.timedOut !== true) return false;
  return wasStopped || isTurning(previous);
}
