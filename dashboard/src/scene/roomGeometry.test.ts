import { create } from "@bufbuild/protobuf";
import { Vector3 } from "three";
import { describe, expect, it } from "vitest";

import { RoomSurfaceSchema, SurfaceKind } from "../gen/proto/jbot/v1/spatial_pb";
import { buildWalls, floorLevel, wallScale } from "./roomGeometry";

function surface(
  kind: SurfaceKind,
  x: number,
  y: number,
  z: number,
  width: number,
  height: number,
  yaw = 0,
) {
  return create(RoomSurfaceSchema, {
    kind,
    size: { x: width, y: height },
    pose: { position: { x, y, z }, orientation: { y: Math.sin(yaw / 2), w: Math.cos(yaw / 2) } },
  });
}

const wall = surface(SurfaceKind.WALL, 0, 1.5, 0, 6, 3);
describe("scanned surfaces", () => {
  it("cuts a reversed window in a rotated wall despite small plane offsets", () => {
    const [section] = buildWalls([
      surface(SurfaceKind.WALL, 3, 1.5, 1, 6, 3, Math.PI / 2),
      surface(SurfaceKind.WINDOW, 3.02, 1.5, 0, 1, 1, -Math.PI / 2),
    ]);
    expect(section?.apertures).toHaveLength(1);
    expect(section?.apertures[0]?.left).toBeCloseTo(0.5);
    expect(
      section?.panels.some((p) => p.left < 1 && p.right > 1 && p.bottom < 1.5 && p.top > 1.5),
    ).toBe(false);
  });

  it("subtracts overlapping and clipped openings once and leaves no threshold wall", () => {
    const [section] = buildWalls([
      wall,
      surface(SurfaceKind.DOOR, 2, 1, 0, 2, 2),
      surface(SurfaceKind.OPENING, 3, 1, 0, 2, 2),
    ]);
    const area = section?.panels.reduce(
      (sum, r) => sum + (r.right - r.left) * (r.top - r.bottom),
      0,
    );
    expect(area).toBeCloseTo(14);
    expect(section?.panels.some((p) => p.right > 1 && p.bottom < 2)).toBe(false);
  });

  it("retains unpaired frames without cutting perpendicular or distant walls", () => {
    const sections = buildWalls([
      wall,
      surface(SurfaceKind.DOOR, 0, 1, 0, 1, 2, Math.PI / 2),
      surface(SurfaceKind.WINDOW, 0, 1, 1, 1, 1),
    ]);
    expect(sections).toHaveLength(3);
    expect(sections[0]?.apertures).toHaveLength(0);
    expect(sections[1]?.apertures[0]?.kind).toBe(SurfaceKind.DOOR);
  });

  it("uses a measured floor, then the median wall base, then the origin", () => {
    const high = surface(SurfaceKind.WALL, 1, 2, 0, 2, 2);
    const low = surface(SurfaceKind.WALL, 1, 0, 0, 2, 2);
    expect(floorLevel([high, wall, low])).toBe(0);
    expect(floorLevel([wall, surface(SurfaceKind.FLOOR, 0, -0.4, 0, 4, 3)])).toBeCloseTo(-0.4);
    expect(floorLevel([])).toBe(0);
  });

  it.each([0, Math.PI])("cuts the near wall and preserves the far wall at yaw %s", (yaw) => {
    const [section] = buildWalls([surface(SurfaceKind.WALL, 0, 1.5, 0, 6, 3, yaw)]);
    if (!section) throw new Error("Expected a wall");
    const focus = new Vector3(0, 1, -2);
    expect(wallScale(section, new Vector3(0, 4, 6), focus) * section.height).toBeCloseTo(0.12);
    expect(wallScale(section, new Vector3(0, 4, -6), focus)).toBe(1);
    expect(wallScale(section, new Vector3(0, 10, -2), focus) * section.height).toBeCloseTo(0.12);
  });
});
