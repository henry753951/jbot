import { describe, expect, it } from "vitest";

import { driveKeyFor, keysStick, pointerStick, stickTwist } from "./stick";

const LIMITS = { linearMps: 0.4, angularRps: 2 };

describe("pointerStick", () => {
  it("maps screen offsets to stick axes with forward up", () => {
    expect(pointerStick(30, -15, 60)).toEqual({ x: 0.5, y: 0.25 });
  });

  it("stays inside the unit disc when the pointer leaves the pad", () => {
    const stick = pointerStick(300, 400, 50);
    expect(Math.hypot(stick.x, stick.y)).toBeCloseTo(1);
    expect(stick.x).toBeCloseTo(0.6);
    expect(stick.y).toBeCloseTo(-0.8);
  });
});

describe("keysStick", () => {
  it("drives full forward on one key", () => {
    expect(keysStick(new Set(["forward"]))).toEqual({ x: 0, y: 1 });
  });

  it("keeps a diagonal inside the unit disc", () => {
    const stick = keysStick(new Set(["forward", "right"]));
    expect(stick.x).toBeCloseTo(Math.SQRT1_2);
    expect(stick.y).toBeCloseTo(Math.SQRT1_2);
  });

  it("cancels opposite keys", () => {
    expect(keysStick(new Set(["left", "right", "back"]))).toEqual({ x: 0, y: -1 });
  });

  it("knows WASD by position and the arrow keys", () => {
    expect(["KeyW", "KeyA", "KeyS", "KeyD", "ArrowUp", "KeyQ"].map(driveKeyFor)).toEqual([
      "forward",
      "left",
      "back",
      "right",
      "forward",
      undefined,
    ]);
  });
});

describe("stickTwist", () => {
  it("scales forward deflection to the linear limit", () => {
    const twist = stickTwist({ x: 0, y: 0.5 }, LIMITS);
    expect(twist.linearMps).toBeCloseTo(0.2);
    expect(twist.angularRps).toBeCloseTo(0);
  });

  it("turns clockwise, a negative rate, when pushed right", () => {
    expect(stickTwist({ x: 1, y: 0 }, LIMITS).angularRps).toBe(-2);
    expect(stickTwist({ x: -0.5, y: 0 }, LIMITS).angularRps).toBe(1);
  });

  it("ignores a resting thumb near the centre", () => {
    expect(stickTwist({ x: 0.05, y: 0.05 }, LIMITS)).toEqual({ linearMps: 0, angularRps: 0 });
  });
});
