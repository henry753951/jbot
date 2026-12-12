import type { Twist } from "../../gen/proto/jbot/v1/drive_pb";

/** Stick deflection in the unit disc: +x right, +y forward. */
export interface Stick {
  x: number;
  y: number;
}

export interface SpeedLimits {
  linearMps: number;
  angularRps: number;
}

export type DriveKey = "forward" | "back" | "left" | "right";

const KEY_CODES: Readonly<Record<string, DriveKey>> = {
  KeyW: "forward",
  ArrowUp: "forward",
  KeyS: "back",
  ArrowDown: "back",
  KeyA: "left",
  ArrowLeft: "left",
  KeyD: "right",
  ArrowRight: "right",
};

/** Deflections smaller than this are a resting thumb, not a request to creep. */
const DEAD_ZONE = 0.12;

/** The drive key a `KeyboardEvent.code` stands for, by position so WASD works on any layout. */
export function driveKeyFor(code: string): DriveKey | undefined {
  return KEY_CODES[code];
}

function clampToDisc(x: number, y: number): Stick {
  const length = Math.hypot(x, y);
  return length > 1 ? { x: x / length, y: y / length } : { x, y };
}

/** Stick for a pointer `dx`, `dy` pixels from the pad centre (screen axes, +y down). */
export function pointerStick(dx: number, dy: number, radius: number): Stick {
  return clampToDisc(dx / radius, -dy / radius);
}

export function keysStick(keys: ReadonlySet<DriveKey>): Stick {
  const axis = (positive: DriveKey, negative: DriveKey) =>
    Number(keys.has(positive)) - Number(keys.has(negative));
  return clampToDisc(axis("right", "left"), axis("forward", "back"));
}

/**
 * Body twist for a stick deflection. Forward drives forward; right turns
 * clockwise seen from above, which is a negative angular rate.
 */
export function stickTwist(
  stick: Stick,
  limits: SpeedLimits,
): Pick<Twist, "linearMps" | "angularRps"> {
  if (Math.hypot(stick.x, stick.y) < DEAD_ZONE) return { linearMps: 0, angularRps: 0 };
  return {
    linearMps: stick.y * limits.linearMps,
    angularRps: -stick.x * limits.angularRps,
  };
}
