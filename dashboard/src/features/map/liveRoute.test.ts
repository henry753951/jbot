import { create } from "@bufbuild/protobuf";
import { it, expect } from "vitest";
import { RoomMapSchema, RoutePreviewSchema, SurfaceKind } from "../../gen/proto/jbot/v1/spatial_pb";
import { checked, solve, withdrawn } from "./liveRoute";
import { cornerRadius } from "./footprint";

const map = create(RoomMapSchema, {
  id: "room",
  surfaces: [
    {
      kind: SurfaceKind.FLOOR,
      size: { x: 4, y: 3 },
      pose: { position: {}, orientation: { w: Math.SQRT1_2, x: -Math.SQRT1_2 } },
    },
  ],
});
const route = create(RoutePreviewSchema, {
  roomId: "room",
  bodyWidthM: 0.18,
  bodyLengthM: 0.24,
  clearanceM: 0.2,
  waypoints: [{ x: -1 }, { x: 1 }],
  path: [{ x: -1 }, { x: 1 }],
});
const key = (x: number, z: number) => ((1024 + x) | ((512 + 3) << 11) | ((1024 + z) << 21)) >>> 0;
it("reroutes a conflicting preview, renews only fresh checks and preserves waypoints", () => {
  const cells = new Set([key(0, 0)]);
  expect(checked(route, cells, 1n)).toBeUndefined();
  const next = solve({ map, route, cells });
  expect(next.path.length).toBeGreaterThan(2);
  expect(next.waypoints).toEqual(route.waypoints);
  expect(checked(next, cells, 2n)?.depthCheck).toBe(2n);
  const stale = checked(next, undefined, 3n);
  expect(stale?.unknownSegments).toHaveLength(next.path.length - 1);
  expect(stale?.depthCheck).toBe(0n);
  cells.add(key(-20, 0));
  expect(checked(next, cells, 4n)).toBeUndefined();
  const withdrawn = solve({ map, route: next, cells });
  expect(withdrawn.noRoute).toBe(true);
  expect(withdrawn.path).toHaveLength(0);
  cells.clear();
  expect(solve({ map, route: withdrawn, cells }).path).toHaveLength(2);
});
it("uses the diagonal when an unsafe radius would miss a corner during a pivot", () => {
  expect(cornerRadius(0.18, 0.24, 0.05)).toBeCloseTo(0.2);
  const long = { ...route, bodyLengthM: 0.8, clearanceM: 0.1 };
  const cells = new Set([key(0, 7)]);
  expect(checked(long, cells, 1n)).toBeUndefined();
  expect(solve({ map, route: long, cells }).clearanceM).toBeGreaterThan(0.4);
});

it("withdraws a blocked line before a detour is available, then recovers from the stored stops", () => {
  const cells = new Set([key(0, 0)]);
  const blocked = withdrawn({ ...route, depthCheck: 123n, unknownSegments: [0] });
  expect(blocked.path).toEqual([]);
  expect(blocked.noRoute).toBe(true);
  expect(blocked.depthCheck).toBe(0n);
  expect(blocked.unknownSegments).toEqual([]);
  expect(blocked.waypoints).toEqual(route.waypoints);
  const detour = solve({ map, route: blocked, cells });
  expect(detour.path.length).toBeGreaterThan(2);
  expect(checked(detour, cells, 124n)?.depthCheck).toBe(124n);
});

it("goes as close as it can to a goal among obstacles, and past a chair that has moved", () => {
  const ring = new Set<number>();
  for (let i = -4; i <= 4; i++)
    for (let j = -4; j <= 4; j++)
      if (Math.max(Math.abs(i), Math.abs(j)) === 4) ring.add(key(20 + i, j));
  expect(solve({ map, route, cells: ring }).noRoute).toBe(true);
  const near = solve({ map, route, cells: ring, approach: true });
  expect(near.path.at(-1)?.x).toBeGreaterThan(0.4);
  expect(near.path.at(-1)?.x).toBeLessThan(0.7);
  expect(checked(near, ring, 1n)).toBeDefined();

  const chair = create(RoomMapSchema, {
    id: map.id,
    surfaces: map.surfaces,
    objects: [
      {
        category: "chair",
        size: { x: 0.6, y: 1, z: 0.6 },
        pose: { position: { x: 1, y: 0.5 }, orientation: { w: 1 } },
      },
    ],
  });
  expect(solve({ map: chair, route, cells: new Set([key(-30, 25)]) }).path).toHaveLength(2);
});
