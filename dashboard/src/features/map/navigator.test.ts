import { Vector2 } from "three";
import { describe, expect, it } from "vitest";

import { pathAhead } from "./follower";
import { Navigator } from "./navigator";
import type { NavigationInput, NavigationStep } from "./navigator";

const cell = (x: number, z: number, height = 3) =>
  ((1024 + Math.floor(x * 20)) | ((512 + height) << 11) | ((1024 + Math.floor(z * 20)) << 21)) >>>
  0;
const FLOOR = cell(3, 3, 0);

/** A robot that does what it is told, on a floor of its own. */
class Trip {
  nowMs = 0;
  pose = { x: 0, z: 0, heading: 0 };
  cells = new Set([FLOOR]);
  input: Partial<NavigationInput> = {};
  moves = true;
  /** Wheel speed, in m/s, below which a standing robot does not start. */
  stictionMps = 0;
  private isRolling = false;
  readonly navigator = new Navigator();

  constructor(public path: Vector2[]) {}

  step(): NavigationStep {
    this.nowMs += 50;
    const result = this.navigator.step({
      nowMs: this.nowMs,
      pose: { ...this.pose, receivedAtMs: this.nowMs },
      depth: { cells: this.cells, ageMs: 0 },
      path: this.path,
      floorLevel: 0,
      bodyWidthM: 0.18,
      ...this.input,
    });
    const wheel = Math.abs(result.twist.linearMps) + Math.abs(result.twist.angularRps) * 0.065;
    this.isRolling = wheel > (this.isRolling ? 0 : this.stictionMps);
    if (this.moves && this.isRolling) {
      this.pose.heading += result.twist.angularRps * 0.05;
      this.pose.x -= Math.sin(this.pose.heading) * result.twist.linearMps * 0.05;
      this.pose.z -= Math.cos(this.pose.heading) * result.twist.linearMps * 0.05;
    }
    return result;
  }

  /** Steps until the trip ends, or for `seconds`. */
  run(seconds: number, each: (step: NavigationStep) => void = () => undefined) {
    let last = this.step();
    for (let i = 0; i < seconds * 20 && !last.finished; i++) {
      each(last);
      last = this.step();
    }
    return last;
  }
}

describe("Navigator", () => {
  it.each([
    ["ahead", [new Vector2(0, 0), new Vector2(0, -1)]],
    ["behind", [new Vector2(0, 0), new Vector2(0, 1)]],
    ["round a corner", [new Vector2(0, 0), new Vector2(1, 0), new Vector2(1, 1)]],
    ["there and back", [new Vector2(0, 0), new Vector2(0, -1), new Vector2(0.3, 0)]],
  ])("reaches a goal %s without leaving the route", (_, path) => {
    const trip = new Trip(path);
    expect(trip.run(60, (step) => expect(step.replan).toBeUndefined()).finished).toBe("arrived");
    const goal = path.at(-1);
    expect(Math.hypot(trip.pose.x - (goal?.x ?? 0), trip.pose.z - (goal?.y ?? 0))).toBeLessThan(
      0.1,
    );
  });

  it("starts from rest on wheels that stick", () => {
    const goal = new Vector2(0.8, 0.6);
    const trip = new Trip([new Vector2(0, 0), goal]);
    trip.stictionMps = 0.24;
    expect(trip.run(60).finished).toBe("arrived");
    expect(Math.hypot(trip.pose.x - goal.x, trip.pose.z - goal.y)).toBeLessThan(0.1);
  });

  it("stops before an obstacle that appears ahead and asks for a new route", () => {
    const trip = new Trip([new Vector2(0, 0), new Vector2(0, -2)]);
    trip.run(4);
    const seenAt = trip.pose.z;
    trip.cells = new Set([FLOOR, cell(0, seenAt - 0.3)]);
    const step = trip.step();
    expect(step).toMatchObject({
      twist: { linearMps: 0, angularRps: 0 },
      hold: "obstacle",
      replan: true,
    });
    trip.cells = new Set([FLOOR]);
    expect(trip.run(60).finished).toBe("arrived");
  });

  it.each<[string, Partial<NavigationInput>, string]>([
    ["the phone loses its position", { pose: undefined }, "position"],
    ["poses stop arriving", { pose: { x: 0, z: 0, heading: 0, receivedAtMs: -1000 } }, "position"],
    ["live depth is off", { depth: undefined }, "depth"],
    ["depth stops updating", { depth: { cells: new Set([FLOOR]), ageMs: 3500 } }, "depth"],
    ["the route is withdrawn", { path: undefined }, "route"],
  ])("stands still while %s, then carries on or gives up", (_, input, hold) => {
    const trip = new Trip([new Vector2(0, 0), new Vector2(0, -1)]);
    trip.run(1);
    trip.input = input;
    expect(trip.step()).toMatchObject({ twist: { linearMps: 0, angularRps: 0 }, hold });
    trip.input = {};
    expect(trip.step().twist.linearMps).toBeGreaterThan(0);
    trip.input = input;
    expect(trip.run(30).finished).toBe("gave-up");
  });

  it("goes as close as it can, faces the goal, looks, and carries on once the way is clear", () => {
    const goal = new Vector2(1, -1);
    const trip = new Trip([new Vector2(0, 0), new Vector2(0, -1)]);
    trip.input = { goal };
    let looked = false;
    const last = trip.run(60, (step) => {
      if (step.hold !== "looking" || !step.replan) return;
      looked = true;
      expect(Math.abs(trip.pose.heading + Math.PI / 2)).toBeLessThan(0.4);
      trip.path = [new Vector2(trip.pose.x, trip.pose.z), goal];
    });
    expect(looked).toBe(true);
    expect(last.finished).toBe("arrived");
    expect(Math.hypot(trip.pose.x - goal.x, trip.pose.z - goal.y)).toBeLessThan(0.1);
  });

  it("stops there when the goal is still blocked after looking", () => {
    const trip = new Trip([new Vector2(0, 0), new Vector2(0, -1)]);
    trip.input = { goal: new Vector2(1, -1) };
    expect(trip.run(60).finished).toBe("as-close-as-possible");
  });

  it("ends the trip when the wheels turn but the robot does not move", () => {
    const trip = new Trip([new Vector2(0, 0), new Vector2(0, -1)]);
    trip.moves = false;
    expect(trip.run(10).finished).toBe("stuck");
  });

  it("keeps its place when the same route is published again", () => {
    const trip = new Trip([new Vector2(0, 0), new Vector2(0, -2)]);
    trip.run(10);
    trip.path = trip.path.map((p) => p.clone());
    expect(trip.step().twist.linearMps).toBeGreaterThan(0);
  });

  it("asks for a new route when pushed off it", () => {
    const trip = new Trip([new Vector2(0, 0), new Vector2(0, -2)]);
    trip.run(2);
    trip.pose.x += 0.4;
    expect(trip.step()).toMatchObject({ hold: "route", replan: true });
  });
});

describe("pathAhead", () => {
  const path = [new Vector2(0, 0), new Vector2(1, 0), new Vector2(1, 1)];

  it("drops what the robot has already driven", () => {
    expect(pathAhead(path, 0).points).toEqual(path);
    expect(pathAhead(path, 1.25)).toEqual({
      points: [new Vector2(1, 0.25), new Vector2(1, 1)],
      firstSegment: 1,
    });
    expect(pathAhead(path, 2).points).toEqual([]);
  });
});
