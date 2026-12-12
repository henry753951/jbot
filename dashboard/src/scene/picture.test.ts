import { Quaternion, Vector3 } from "three";
import { describe, expect, it } from "vitest";

import { farFaceUvs, uprightTurns } from "./picture";
import type { QuarterTurns } from "./picture";

// Far-face vertices: bottom left, bottom right, top right, bottom left, top right, top left.
const BOTTOM_LEFT = 0;
const BOTTOM_RIGHT = 1;
const TOP_LEFT = 5;

function uvAt(uvs: Float32Array, vertex: number): [number, number] {
  return [uvs[vertex * 2] ?? NaN, uvs[vertex * 2 + 1] ?? NaN];
}

/** The face corner that shows the image's top-left pixel. */
function cornerShowingImageTopLeft(uvs: Float32Array): number {
  const corners = [BOTTOM_LEFT, BOTTOM_RIGHT, 2, TOP_LEFT];
  return corners.reduce((best, vertex) => {
    const [s, t] = uvAt(uvs, vertex);
    const [bs, bt] = uvAt(uvs, best);
    return s + t < bs + bt ? vertex : best;
  });
}

/** Width over height of the image region on the face, in image pixels. */
function shownAspect(uvs: Float32Array, imageAspect: number): number {
  const [s0, t0] = uvAt(uvs, BOTTOM_LEFT);
  const [sx, tx] = uvAt(uvs, BOTTOM_RIGHT);
  const [sy, ty] = uvAt(uvs, TOP_LEFT);
  const along = (ds: number, dt: number) => Math.hypot(ds * imageAspect, dt);
  return along(sx - s0, tx - t0) / along(sy - s0, ty - t0);
}

// Looking along -Z with the camera's +X pointing at the floor: an upright portrait phone.
const PORTRAIT = new Quaternion().setFromAxisAngle(new Vector3(0, 0, 1), -Math.PI / 2);
const UPSIDE_DOWN = new Quaternion().setFromAxisAngle(new Vector3(0, 0, 1), Math.PI / 2);
const LANDSCAPE_FLIPPED = new Quaternion().setFromAxisAngle(new Vector3(0, 0, 1), Math.PI);

describe("upright picture orientation", () => {
  it("takes the phone's usual turn without a pose", () => {
    expect(uprightTurns(480, 640)).toBe(1);
    expect(uprightTurns(640, 480)).toBe(0);
  });

  it("follows gravity like the phone's interface", () => {
    expect(uprightTurns(480, 640, PORTRAIT)).toBe(1);
    expect(uprightTurns(480, 640, UPSIDE_DOWN)).toBe(3);
    expect(uprightTurns(640, 480, new Quaternion())).toBe(0);
    expect(uprightTurns(640, 480, LANDSCAPE_FLIPPED)).toBe(2);
  });
});

describe("far face texture coordinates", () => {
  it("puts the image's top left where the camera saw it", () => {
    // Landscape .up: image top is camera +Y, image left camera -X.
    expect(cornerShowingImageTopLeft(farFaceUvs(0, 4 / 3, 4 / 3))).toBe(TOP_LEFT);
    // Portrait .right: image top is camera -X, image left camera -Y.
    expect(cornerShowingImageTopLeft(farFaceUvs(1, 3 / 4, 4 / 3))).toBe(BOTTOM_LEFT);
    // .down: top is camera -Y, left camera +X.
    expect(cornerShowingImageTopLeft(farFaceUvs(2, 4 / 3, 4 / 3))).toBe(BOTTOM_RIGHT);
    // .left: top is camera +X, left camera +Y.
    expect(cornerShowingImageTopLeft(farFaceUvs(3, 3 / 4, 4 / 3))).toBe(2);
  });

  it("uses the whole picture when it has the face's shape", () => {
    for (const turns of [0, 1, 2, 3] as const) {
      const imageAspect = turns % 2 === 0 ? 4 / 3 : 3 / 4;
      const uvs = farFaceUvs(turns, imageAspect, 4 / 3);
      expect(Math.min(...uvs)).toBeCloseTo(0);
      expect(Math.max(...uvs)).toBeCloseTo(1);
    }
  });

  it("crops a picture of another shape instead of stretching it", () => {
    const cases: [QuarterTurns, number][] = [
      [0, 16 / 9],
      [0, 1],
      [1, 9 / 16],
      [1, 3 / 4],
      [3, 1],
    ];
    for (const [turns, imageAspect] of cases) {
      const uvs = farFaceUvs(turns, imageAspect, 4 / 3);
      expect(shownAspect(uvs, imageAspect)).toBeCloseTo(4 / 3);
      expect(Math.min(...uvs)).toBeGreaterThanOrEqual(0);
      expect(Math.max(...uvs)).toBeLessThanOrEqual(1);
    }
  });
});
