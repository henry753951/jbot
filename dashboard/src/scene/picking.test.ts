import { Quaternion, Ray, Vector3 } from "three";
import { describe, expect, it } from "vitest";

import { OrientedBox, pickNearest, rayBoxDistance } from "./picking";
import type { PickTarget } from "./picking";

const turned = new Quaternion().setFromAxisAngle(new Vector3(0, 1, 0), Math.PI / 4);

function boxAt(x: number, half: number, quaternion = new Quaternion()) {
  return new OrientedBox().set(new Vector3(x, 0, 0), quaternion, new Vector3(half, half, half));
}

function target(box: OrientedBox): PickTarget {
  return { label: () => "", place: (out) => (out.set(box.center, box.quaternion, box.half), true) };
}

describe("picking", () => {
  const down = new Ray(new Vector3(0, 5, 0), new Vector3(0, -1, 0));

  it("hits a box from above at its top face", () => {
    expect(rayBoxDistance(down, boxAt(0, 0.5))).toBeCloseTo(4.5);
    expect(rayBoxDistance(down, boxAt(2, 0.5))).toBeNull();
  });

  it("respects rotation: a turned box reaches its corner further out", () => {
    const sideways = new Ray(new Vector3(0.65, 5, 0), new Vector3(0, -1, 0));
    expect(rayBoxDistance(sideways, boxAt(0, 0.5))).toBeNull();
    expect(rayBoxDistance(sideways, boxAt(0, 0.5, turned))).not.toBeNull();
  });

  it("picks the nearest of overlapping targets", () => {
    const tall = new OrientedBox().set(
      new Vector3(0, 0, 0),
      new Quaternion(),
      new Vector3(0.2, 2, 0.2),
    );
    expect(
      pickNearest(down, [target(boxAt(0, 0.5)), target(tall)], {
        camera: down.origin,
        focus: new Vector3(),
      }),
    ).toBe(1);
    expect(
      pickNearest(down, [target(boxAt(3, 0.5))], { camera: down.origin, focus: new Vector3() }),
    ).toBe(-1);
  });

  it("knows how tall a box stands once rotated", () => {
    const tipped = new Quaternion().setFromAxisAngle(new Vector3(0, 0, 1), Math.PI / 2);
    const box = new OrientedBox().set(new Vector3(), tipped, new Vector3(1, 0.1, 0.2));
    expect(box.halfHeight()).toBeCloseTo(1);
  });
});
