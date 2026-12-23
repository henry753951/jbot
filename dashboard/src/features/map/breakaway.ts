import type { GroundPose } from "../../scene/RobotMarker";
import { STANDSTILL, wrapAngle } from "./follower";
import type { BodyTwist } from "./follower";

/** Rises from barely enough to turn until the robot does. */
const PIVOT_FROM_RPS = 0.5;
const PIVOT_TO_RPS = 4;
const PIVOT_RISE_RPS2 = 3;
/** Turn at most this much at a time, then stop and look again. */
const PIVOT_STEP_RAD = 0.3;
const PIVOT_REST_MS = 350;

const MOVING_MPS = 0.05;
const MOVED_OVER_MS = 200;
const BOOST_RISE_MPS2 = 0.2;
const MAX_BOOST_MPS = 0.15;

/**
 * Gets a robot moving that needs more to start than to keep going. Wheels that
 * stand still under a twist get a rising push until the phone sees them move;
 * turns on the spot go in short pulses, because poses arrive too late to stop
 * a continuous one at the right heading.
 */
export class Breakaway {
  private pulse: { heading: number; atMs: number; goalRad: number } | undefined;
  private restUntilMs = 0;
  private past: (GroundPose & { atMs: number })[] = [];
  private boostMps = 0;
  private lastMs: number | undefined;

  reset() {
    this.pulse = undefined;
    this.past = [];
    this.boostMps = 0;
    this.lastMs = undefined;
  }

  /** The twist for a pulsed turn by `errorRad`, positive to the left. */
  pivot(errorRad: number, pose: GroundPose, nowMs: number): BodyTwist {
    this.past = [];
    this.boostMps = 0;
    this.lastMs = undefined;
    if (nowMs < this.restUntilMs) return STANDSTILL;
    this.pulse ??= {
      heading: pose.heading,
      atMs: nowMs,
      goalRad: Math.min(PIVOT_STEP_RAD, Math.abs(errorRad) / 2),
    };
    if (Math.abs(wrapAngle(pose.heading - this.pulse.heading)) >= this.pulse.goalRad) {
      this.pulse = undefined;
      this.restUntilMs = nowMs + PIVOT_REST_MS;
      return STANDSTILL;
    }
    const seconds = (nowMs - this.pulse.atMs) / 1000;
    const rate = Math.min(PIVOT_TO_RPS, PIVOT_FROM_RPS + PIVOT_RISE_RPS2 * seconds);
    return { linearMps: 0, angularRps: Math.sign(errorRad) * rate };
  }

  /** `twist`, faster for as long as the robot does not follow it. */
  drive(twist: BodyTwist, pose: GroundPose, nowMs: number): BodyTwist {
    this.pulse = undefined;
    const elapsed = (nowMs - (this.lastMs ?? nowMs)) / 1000;
    this.lastMs = nowMs;
    this.past.push({ x: pose.x, z: pose.z, heading: pose.heading, atMs: nowMs });
    this.past = this.past.filter((p) => nowMs - p.atMs <= MOVED_OVER_MS);
    const [first] = this.past;
    if (first && nowMs - first.atMs >= MOVED_OVER_MS / 2) {
      const speed = Math.hypot(pose.x - first.x, pose.z - first.z) / ((nowMs - first.atMs) / 1000);
      const change = (speed < MOVING_MPS ? 1 : -3) * BOOST_RISE_MPS2 * elapsed;
      this.boostMps = Math.max(0, Math.min(MAX_BOOST_MPS, this.boostMps + change));
    }
    return { ...twist, linearMps: twist.linearMps + this.boostMps };
  }
}
