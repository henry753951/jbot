import { Euler, Matrix4, Quaternion, Vector3 } from "three";
import { describe, expect, it } from "vitest";

import { floorSection, viewEdges, viewRectangle } from "./frustum";

const FOV = { x: (64 * Math.PI) / 180, y: (50 * Math.PI) / 180 };

/** An ARKit camera transform: +Y up, looking along local -Z, Euler order YXZ (yaw, pitch, roll). */
function cameraAt(position: Vector3, yaw: number, pitch: number, roll: number) {
  const quaternion = new Quaternion().setFromEuler(new Euler(pitch, yaw, roll, "YXZ"));
  return new Matrix4().compose(position, quaternion, new Vector3(1, 1, 1));
}

function extent(polygon: [number, number][]) {
  const xs = polygon.map(([x]) => x);
  const zs = polygon.map(([, z]) => z);
  return {
    minX: Math.min(...xs),
    maxX: Math.max(...xs),
    minZ: Math.min(...zs),
    maxZ: Math.max(...zs),
  };
}

describe("view rectangle", () => {
  it("lies along -Z with the long side on local X", () => {
    const corners = viewRectangle(FOV, 2);
    for (const corner of corners) expect(corner.z).toBe(-2);
    const width = Math.max(...corners.map((c) => c.x)) * 2;
    const height = Math.max(...corners.map((c) => c.y)) * 2;
    expect(width).toBeCloseTo(4 * Math.tan(FOV.x / 2));
    expect(width / height).toBeCloseTo(Math.tan(FOV.x / 2) / Math.tan(FOV.y / 2));
  });

  it("draws a truncated pyramid as 12 edges and a full one as 8 meeting at the lens", () => {
    expect(viewEdges(FOV, 0.05, 0.2)).toHaveLength(12);
    const pyramid = viewEdges(FOV, 0, 3);
    expect(pyramid).toHaveLength(8);
    expect(pyramid.filter(([from]) => from.length() === 0)).toHaveLength(4);
  });
});

describe("floor section", () => {
  it("is the view rectangle straight below a camera looking down", () => {
    const section = floorSection(FOV, 3, cameraAt(new Vector3(1, 1.5, 2), 0, -Math.PI / 2, 0), 0);
    const { minX, maxX, minZ, maxZ } = extent(section);
    expect(section).toHaveLength(4);
    expect((minX + maxX) / 2).toBeCloseTo(1);
    expect((minZ + maxZ) / 2).toBeCloseTo(2);
    // Looking down, the camera's up (+Y) points along room -Z and its long side stays on X.
    expect(maxX - minX).toBeCloseTo(3 * Math.tan(FOV.x / 2));
    expect(maxZ - minZ).toBeCloseTo(3 * Math.tan(FOV.y / 2));
  });

  it("starts where the lower edge of a level view meets the floor and ends at the range", () => {
    const height = 0.3;
    const section = floorSection(FOV, 3, cameraAt(new Vector3(0, height, 0), 0, 0, 0), 0);
    const { minZ, maxZ } = extent(section);
    expect(maxZ).toBeCloseTo(-height / Math.tan(FOV.y / 2));
    expect(minZ).toBeCloseTo(-3);
  });

  it("follows yaw: turned a quarter left, the view lands on -X", () => {
    const section = floorSection(FOV, 3, cameraAt(new Vector3(0, 0.3, 0), Math.PI / 2, -0.4, 0), 0);
    const { maxX } = extent(section);
    expect(maxX).toBeLessThan(0);
  });

  it("swaps width and depth when the camera rolls a quarter turn", () => {
    const down = (roll: number) =>
      extent(floorSection(FOV, 3, cameraAt(new Vector3(0, 1, 0), 0, -Math.PI / 2, roll), 0));
    const flat = down(0);
    const rolled = down(Math.PI / 2);
    expect(rolled.maxX - rolled.minX).toBeCloseTo(flat.maxZ - flat.minZ);
    expect(rolled.maxZ - rolled.minZ).toBeCloseTo(flat.maxX - flat.minX);
  });

  it("is empty when the camera looks above the floor or sits out of range", () => {
    expect(floorSection(FOV, 3, cameraAt(new Vector3(0, 0.3, 0), 0, 0.6, 0), 0)).toEqual([]);
    expect(floorSection(FOV, 3, cameraAt(new Vector3(0, 5, 0), 0, -Math.PI / 2, 0), 0)).toEqual([]);
  });

  it("winds counter-clockwise seen from above", () => {
    const section = floorSection(FOV, 3, cameraAt(new Vector3(0, 1, 0), 0.3, -1, 0.2), 0);
    let twiceArea = 0;
    section.forEach(([x, z], i) => {
      const [nx, nz] = section[(i + 1) % section.length] ?? [x, z];
      twiceArea += x * nz - nx * z;
    });
    // Negative in (x, z) is counter-clockwise from +Y, since +Z points toward the viewer.
    expect(twiceArea).toBeLessThan(0);
  });
});
