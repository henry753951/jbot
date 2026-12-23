import { Vector2 } from "three";

import type { Twist } from "../../gen/proto/jbot/v1/drive_pb";
import type { GroundPose } from "../../scene/RobotMarker";

export type BodyTwist = Pick<Twist, "linearMps" | "angularRps">;
export const STANDSTILL: BodyTwist = { linearMps: 0, angularRps: 0 };

const CRUISE_MPS = 0.1;
const CREEP_MPS = 0.05;
const MAX_TURN_RPS = 1;
const LOOKAHEAD_M = 0.22;
const SLOW_WITHIN_M = 0.3;
const ARRIVED_WITHIN_M = 0.08;
/** Pivot on the spot beyond the first error, until it is below the second. */
const PIVOT_ABOVE_RAD = 0.6;
const PIVOT_UNTIL_RAD = 0.2;

/** How far along `path` the robot is, in metres, and whether it is pivoting. */
export interface Progress {
  travelledM: number;
  pivoting: boolean;
}

export interface FollowStep extends Progress {
  /** Zero while pivoting; `Navigator` turns the robot towards `headingErrorRad`. */
  twist: BodyTwist;
  /** Left turn that would face the robot towards `aim`. */
  headingErrorRad: number;
  arrived: boolean;
  /** Distance from the robot to the path. */
  offsetM: number;
  /** The point on the path the robot steers for. */
  aim: Vector2;
}

/**
 * One step of pure pursuit along `path` (room x, z in metres). Progress only
 * looks a little ahead, so a path that passes close to itself is not cut short.
 */
export function followPath(
  pose: GroundPose,
  path: readonly Vector2[],
  { travelledM, pivoting }: Progress,
): FollowStep | undefined {
  const goal = path.at(-1);
  if (!goal || path.length < 2) return;
  const at = new Vector2(pose.x, pose.z);
  const nearest = nearestOnPath(at, path, travelledM - 0.1, travelledM + 0.5);
  const aim = pointAlong(path, nearest.alongM + LOOKAHEAD_M);
  const step = { travelledM: nearest.alongM, offsetM: nearest.distanceM, aim };
  const remaining = pathLength(path) - nearest.alongM;
  if (
    remaining < ARRIVED_WITHIN_M ||
    (remaining < LOOKAHEAD_M && at.distanceTo(goal) < ARRIVED_WITHIN_M)
  )
    return { ...step, twist: STANDSTILL, headingErrorRad: 0, arrived: true, pivoting: false };

  // Robot forward is (-sin, -cos) of the heading in (x, z); positive turns left.
  const error = wrapAngle(Math.atan2(at.x - aim.x, at.y - aim.y) - pose.heading);
  const pivot = Math.abs(error) > (pivoting ? PIVOT_UNTIL_RAD : PIVOT_ABOVE_RAD);
  const turn = Math.max(-MAX_TURN_RPS, Math.min(MAX_TURN_RPS, 1.8 * error));
  const twist = pivot
    ? STANDSTILL
    : {
        linearMps: Math.max(
          CREEP_MPS,
          CRUISE_MPS * Math.cos(error) * Math.min(1, remaining / SLOW_WITHIN_M),
        ),
        angularRps: turn,
      };
  return { ...step, twist, headingErrorRad: error, arrived: false, pivoting: pivot };
}

export function wrapAngle(angle: number) {
  return Math.atan2(Math.sin(angle), Math.cos(angle));
}

function pathLength(path: readonly Vector2[]) {
  return path.reduce((sum, p, i) => sum + p.distanceTo(path[i - 1] ?? p), 0);
}

/** Closest point to `at` between two distances along `path`. */
export function nearestOnPath(at: Vector2, path: readonly Vector2[], fromM: number, toM: number) {
  let alongM = 0;
  let best = { alongM: Math.max(0, fromM), distanceM: Infinity };
  for (const [i, b] of path.entries()) {
    const a = path[i - 1];
    if (!a) continue;
    const length = a.distanceTo(b);
    const lo = Math.max(0, fromM - alongM);
    const hi = Math.min(length, toM - alongM);
    if (length > 0 && lo <= hi) {
      const direction = b.clone().sub(a).divideScalar(length);
      const t = Math.max(lo, Math.min(hi, at.clone().sub(a).dot(direction)));
      const distanceM = at.distanceTo(a.clone().addScaledVector(direction, t));
      if (distanceM < best.distanceM) best = { alongM: alongM + t, distanceM };
    }
    alongM += length;
  }
  return best;
}

/** The part of `path` still ahead after `travelledM`, and the segment it starts in. */
export function pathAhead(path: readonly Vector2[], travelledM: number) {
  let alongM = 0;
  for (const [i, b] of path.entries()) {
    const a = path[i - 1];
    if (!a) continue;
    alongM += a.distanceTo(b);
    if (alongM > travelledM)
      return { points: [pointAlong(path, travelledM), ...path.slice(i)], firstSegment: i - 1 };
  }
  return { points: [], firstSegment: 0 };
}

function pointAlong(path: readonly Vector2[], distanceM: number) {
  let left = distanceM;
  let last = new Vector2();
  for (const [i, b] of path.entries()) {
    const a = path[i - 1];
    if (a) {
      const length = a.distanceTo(b);
      if (left <= length && length > 0) return a.clone().lerp(b, left / length);
      left -= length;
    }
    last = b;
  }
  return last.clone();
}
