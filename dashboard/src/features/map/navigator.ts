import { Vector2 } from "three";

import type { GroundPose } from "../../scene/RobotMarker";
import { followPath, STANDSTILL, wrapAngle } from "./follower";
import type { BodyTwist, Progress } from "./follower";
import { Breakaway } from "./breakaway";
import { voxelCollision } from "./voxelPlanner";

const POSE_STALE_MS = 400;
/** The phone sends a heartbeat every 2 s even when the surface does not change. */
const DEPTH_STALE_MS = 3000;
const OFF_ROUTE_M = 0.2;
const REPLAN_EVERY_MS = 1000;
const GIVE_UP_AFTER_MS = 20_000;
/** The floor strip right in front of the robot that must be free of obstacles. */
const AHEAD_FROM_M = 0.08;
const AHEAD_TO_M = 0.35;
/** A path ending this far from the goal stops short of it. */
export const SHORT_OF_GOAL_M = 0.12;
const FACING_RAD = 0.25;
/** Time for the phone to see what is there now and forget what is not. */
const LOOK_MS = 1500;
const NO_WAY_AFTER_LOOK_MS = 4000;
const STUCK_AFTER_MS = 3500;
const STUCK_MOVED_M = 0.03;
const STUCK_TURNED_RAD = 0.12;

export interface NavigationInput {
  nowMs: number;
  /** Undefined unless the phone is tracking in this room. */
  pose: (GroundPose & { receivedAtMs: number }) | undefined;
  /** Undefined unless live depth is on; `ageMs` is since its last update. */
  depth: { cells: ReadonlySet<number>; ageMs: number } | undefined;
  /** The route checked against live depth, or undefined while there is none. */
  path: readonly Vector2[] | undefined;
  /** Where the trip should end; the path may stop short of it. */
  goal?: Vector2 | undefined;
  floorLevel: number;
  bodyWidthM: number;
}

export type Hold = "position" | "depth" | "route" | "obstacle" | "looking";

export interface NavigationStep {
  twist: BodyTwist;
  /** Why the robot stands still for now, if it does. */
  hold?: Hold;
  /** The route no longer fits; plan again from where the robot is. */
  replan?: boolean;
  finished?: "arrived" | "as-close-as-possible" | "stuck" | "gave-up";
}

/**
 * Drives one trip. Feed it the newest inputs at the drive command rate and
 * send every twist it returns. Anything missing or stale is a standstill, and
 * the trip carries on by itself once it is back, or ends after 20 s.
 */
export class Navigator {
  private path: readonly Vector2[] | undefined;
  private progress: Progress = { travelledM: 0, pivoting: false };
  private readonly breakaway = new Breakaway();
  private holdingSince: number | undefined;
  private replannedAt = -Infinity;
  private facingSince: number | undefined;
  /** Set after looking from the end of a path that stopped short. */
  private lookedAt: number | undefined;
  private anchor: (GroundPose & { atMs: number }) | undefined;

  step(input: NavigationInput): NavigationStep {
    const { nowMs, pose, depth, path } = input;
    if (!pose || nowMs - pose.receivedAtMs > POSE_STALE_MS) return this.hold("position", nowMs);
    if (!depth || depth.ageMs > DEPTH_STALE_MS) return this.hold("depth", nowMs);
    if (!path || path.length < 2) {
      if (this.lookedAt !== undefined && nowMs - this.lookedAt > NO_WAY_AFTER_LOOK_MS)
        return { twist: STANDSTILL, finished: "as-close-as-possible" };
      return this.hold("route", nowMs, true);
    }
    // Each depth check republishes the route; only a different line starts over.
    if (!isSamePath(path, this.path)) {
      this.progress = { travelledM: 0, pivoting: false };
      this.facingSince = undefined;
    }
    this.path = path;
    const next = followPath(pose, path, this.progress);
    if (!next || next.offsetM > OFF_ROUTE_M) return this.hold("route", nowMs, true);
    this.progress = next;
    if (next.arrived) {
      const end = path.at(-1);
      if (!input.goal || !end || end.distanceTo(input.goal) < SHORT_OF_GOAL_M)
        return { twist: STANDSTILL, finished: "arrived" };
      return this.look(input.goal, pose, nowMs);
    }
    this.lookedAt = undefined;
    if (!next.pivoting && this.isBlockedAhead(pose, next.aim, input))
      return this.hold("obstacle", nowMs, true);
    this.holdingSince = undefined;
    if (this.isStuck(pose, nowMs)) return { twist: STANDSTILL, finished: "stuck" };
    return {
      twist: next.pivoting
        ? this.breakaway.pivot(next.headingErrorRad, pose, nowMs)
        : this.breakaway.drive(next.twist, pose, nowMs),
    };
  }

  /** Faces a goal the path stopped short of, waits for fresh depth, then plans again. */
  private look(goal: Vector2, pose: GroundPose, nowMs: number): NavigationStep {
    this.holdingSince = undefined;
    this.anchor = undefined;
    const error = wrapAngle(Math.atan2(pose.x - goal.x, pose.z - goal.y) - pose.heading);
    if (this.facingSince === undefined && Math.abs(error) > FACING_RAD)
      return { twist: this.breakaway.pivot(error, pose, nowMs), hold: "looking" };
    this.facingSince ??= nowMs;
    if (nowMs - this.facingSince < LOOK_MS) return { twist: STANDSTILL, hold: "looking" };
    this.lookedAt ??= nowMs;
    if (nowMs - this.lookedAt > NO_WAY_AFTER_LOOK_MS)
      return { twist: STANDSTILL, finished: "as-close-as-possible" };
    if (nowMs - this.replannedAt < REPLAN_EVERY_MS) return { twist: STANDSTILL, hold: "looking" };
    this.replannedAt = nowMs;
    return { twist: STANDSTILL, hold: "looking", replan: true };
  }

  private hold(hold: Hold, nowMs: number, replan = false): NavigationStep {
    this.holdingSince ??= nowMs;
    this.anchor = undefined;
    this.breakaway.reset();
    if (nowMs - this.holdingSince > GIVE_UP_AFTER_MS)
      return { twist: STANDSTILL, hold, finished: "gave-up" };
    if (!replan || nowMs - this.replannedAt < REPLAN_EVERY_MS) return { twist: STANDSTILL, hold };
    this.replannedAt = nowMs;
    return { twist: STANDSTILL, hold, replan };
  }

  private isBlockedAhead(
    pose: GroundPose,
    aim: Vector2,
    { depth, floorLevel, bodyWidthM }: NavigationInput,
  ) {
    const at = new Vector2(pose.x, pose.z);
    const direction = aim.clone().sub(at).normalize();
    const hits = depth && voxelCollision(depth.cells, floorLevel, bodyWidthM / 2);
    return !!hits?.(
      at.clone().addScaledVector(direction, AHEAD_FROM_M),
      at.clone().addScaledVector(direction, AHEAD_TO_M),
    );
  }

  /** Wheels turning without the phone moving: caught on something depth cannot see. */
  private isStuck(pose: GroundPose, nowMs: number) {
    const from = this.anchor;
    const turned = from && wrapAngle(pose.heading - from.heading);
    if (
      !from ||
      turned === undefined ||
      Math.hypot(pose.x - from.x, pose.z - from.z) > STUCK_MOVED_M ||
      Math.abs(turned) > STUCK_TURNED_RAD
    ) {
      this.anchor = { ...pose, atMs: nowMs };
      return false;
    }
    return nowMs - from.atMs > STUCK_AFTER_MS;
  }
}

export function isSamePath(a: readonly Vector2[], b: readonly Vector2[] | undefined) {
  return a === b || (a.length === b?.length && a.every((p, i) => b[i]?.equals(p)));
}
