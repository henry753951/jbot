import { create } from "@bufbuild/protobuf";
import { Vector2 } from "three";
import { expect, it } from "vitest";
import { RoomMapSchema, SurfaceKind } from "../../gen/proto/jbot/v1/spatial_pb";
import { planner } from "./route";

const room = create(RoomMapSchema, {
  surfaces: [
    {
      kind: SurfaceKind.FLOOR,
      size: { x: 4, y: 3 },
      pose: { position: {}, orientation: { w: Math.SQRT1_2, x: -Math.SQRT1_2 } },
    },
  ],
  objects: [{ size: { x: 1, y: 1, z: 1 }, pose: { position: {}, orientation: { w: 1 } } }],
});
it("clears an inflated obstacle and stays inside the scanned floor", () => {
  const { plan } = planner(room, 0.2);
  const a = new Vector2(-1, 0),
    b = new Vector2(1, 0);
  const path = plan([a, b]);
  expect(path[0]).toEqual(a);
  expect(path.at(-1)).toEqual(b);
  for (const [i, p] of path.entries())
    for (let j = 0; j <= 20; j++) {
      const q = p.clone().lerp(path[i + 1] ?? p, j / 20);
      expect(Math.max(Math.abs(q.x), Math.abs(q.y))).toBeGreaterThanOrEqual(0.699);
    }
  expect(plan([a, new Vector2(0, 0)])).toEqual([]);
  expect(plan([a, new Vector2(2, 0)])).toEqual([]);
  expect(planner(room, 0.6).plan([new Vector2(-1.2, 0), new Vector2(1.2, 0)])).toEqual([]);
});
it("preserves explicit stops and rejects unknown floors", () => {
  const stops = [new Vector2(-1, -1), new Vector2(-1, 1), new Vector2(1, 1)];
  const path = planner(room, 0.15).plan(stops);
  expect(path).toEqual(expect.arrayContaining(stops));
  expect(path.length).toBeGreaterThan(3);
  expect(planner(create(RoomMapSchema), 0.15).plan(stops)).toEqual([]);
});

it("distinguishes floor-level openings from closed or narrow doors", () => {
  function crossing(kind: SurfaceKind, width: number) {
    const map = create(RoomMapSchema, {
      surfaces: [
        ...room.surfaces,
        {
          kind: SurfaceKind.WALL,
          size: { x: 4, y: 2.5 },
          pose: { position: { y: 1.25 }, orientation: { w: 1 } },
        },
        { kind, size: { x: width, y: 2 }, pose: { position: { y: 1 }, orientation: { w: 1 } } },
      ],
    });
    return planner(map, 0.2).plan([new Vector2(0, -1), new Vector2(0, 1)]);
  }
  expect(crossing(SurfaceKind.OPENING, 0.9)).toHaveLength(2);
  expect(crossing(SurfaceKind.OPENING, 0.35)).toEqual([]);
  expect(crossing(SurfaceKind.DOOR, 0.9)).toEqual([]);
});

it("does not bridge even a centimetre of missing clearance between floors", () => {
  function crossing(width: number) {
    const map = create(RoomMapSchema, {
      surfaces: [-1, 1].map((x) => ({
        kind: SurfaceKind.FLOOR,
        size: { x: width, y: 3 },
        pose: { position: { x }, orientation: { w: Math.SQRT1_2, x: -Math.SQRT1_2 } },
      })),
    });
    return planner(map, 0.2).plan([new Vector2(-0.98, 0), new Vector2(0.98, 0)]);
  }
  expect(crossing(2.39)).toEqual([]);
  expect(crossing(2.41)).toHaveLength(2);
});

it("routes around nearby obstacles on a crowded map and checks the last obstacle", () => {
  const map = create(RoomMapSchema, {
    surfaces: room.surfaces,
    objects: [
      ...Array.from({ length: 81 }, (_, i) => ({
        pose: { position: { x: -1.8 + i * 0.045, z: 1.26 }, orientation: { w: 1 } },
        size: { x: 0.04, y: 0.1, z: 0.04 },
      })),
      ...room.objects,
    ],
  });
  const path = planner(map, 0.2).plan([new Vector2(-1, 0), new Vector2(1, 0)]);
  expect(path.length).toBeGreaterThan(3);
  expect(path.some((p) => Math.abs(p.y) > 0.7)).toBe(true);
});

it("rejects bad clearance, non-finite points and incomplete or tilted scans", () => {
  const points = [new Vector2(-1, 0)];
  for (const radius of [NaN, Infinity, 0, -0.1])
    expect(planner(room, radius).plan(points)).toEqual([]);
  expect(planner(room, 0.2).plan([new Vector2(NaN, 0)])).toEqual([]);
  for (const object of [
    { size: { x: 1, y: 1, z: 1 } },
    { pose: { position: {}, orientation: { w: 1 } } },
    { pose: { position: {}, orientation: { w: 1 } }, size: { x: 1, y: 1, z: NaN } },
    { pose: { position: {}, orientation: { x: 1, w: 1 } }, size: { x: 1, y: 1, z: 1 } },
  ]) {
    const map = create(RoomMapSchema, { surfaces: room.surfaces, objects: [object] });
    expect(planner(map, 0.2).plan(points)).toEqual([]);
  }
});

it("retains a pivot when smoothing would leave the usable floor", () => {
  const points = [new Vector2(-1, -1.3), new Vector2(1, -1.3), new Vector2(1, 1)];
  const path = planner(room, 0.2).plan(points);
  expect(path).toEqual(expect.arrayContaining(points));
  expect(path.every((p) => p.y >= -1.3)).toBe(true);
});

it("keeps straight segments compact and avoids rounding a reversal", () => {
  const stops = [new Vector2(-1, -1), new Vector2(0, -1), new Vector2(1, -1), new Vector2(-1, -1)];
  expect(planner(room, 0.2).plan(stops)).toEqual(stops);
});

const emptyRoom = create(RoomMapSchema, { surfaces: room.surfaces });
function voxel(x: number, z: number, y = 2) {
  return ((x + 1024) | ((y + 512) << 11) | ((z + 1024) << 21)) >>> 0;
}

function expectClear(path: Vector2[], radius: number, cells: Set<number>) {
  expect(path.length).toBeGreaterThan(2);
  for (const [i, p] of path.entries()) {
    const q = path[i + 1] ?? p;
    const edge = q.clone().sub(p);
    for (const cell of cells) {
      const center = new Vector2(((cell & 2047) - 1023.5) / 20, ((cell >>> 21) - 1023.5) / 20);
      const along = center.clone().sub(p).dot(edge) / (edge.lengthSq() || 1);
      const nearest = p.clone().lerp(q, Math.min(1, Math.max(0, along)));
      expect(nearest.distanceTo(center)).toBeGreaterThan(radius + Math.SQRT2 / 40);
    }
  }
}

it("detours around a live wall and keeps the smoothed corner sweep outside every voxel", () => {
  const cells = new Set(Array.from({ length: 28 }, (_, i) => voxel(0, i - 14)));
  const radius = Math.hypot(0.1, 0.16) + 0.03;
  const stops = [new Vector2(-1, -0.7), new Vector2(1, 0.7), new Vector2(1.3, -0.75)];
  const path = planner(emptyRoom, radius, cells).plan(stops);
  expect(path).toEqual(expect.arrayContaining(stops));
  expectClear(path, radius, cells);
});

it("avoids hazards reached only by a rotating corner, and cannot route through a sealed gap", () => {
  const stops = [new Vector2(-1, 0), new Vector2(1, 0)];
  const cells = new Set([voxel(0, 4)]);
  expect(planner(emptyRoom, 0.1, cells).plan(stops)).toEqual(stops);
  expectClear(planner(emptyRoom, 0.22, cells).plan(stops), 0.22, cells);
  for (let i = -30; i < 30; i++) cells.add(voxel(0, i));
  expect(planner(emptyRoom, 0.22, cells).plan(stops)).toEqual([]);
  expect(planner(emptyRoom, 0.22, cells).plan([new Vector2(0, 0)])).toEqual([]);
});

it("detours on the open side of a mapped box when a new obstacle fills the other side", () => {
  const cells = new Set(Array.from({ length: 20 }, (_, i) => voxel(0, i + 10)));
  const path = planner(room, 0.2, cells).plan([new Vector2(-1, 0), new Vector2(1, 0)]);
  expectClear(path, 0.2, cells);
  expect(path.some((p) => p.y < -0.7)).toBe(true);
});

it("accepts a full 12,000-cell snapshot without turning the floor or ceiling into obstacles", () => {
  const cells = new Set(
    Array.from({ length: 11999 }, (_, i) =>
      voxel((i % 120) - 60, Math.floor(i / 120) - 50, i % 2 ? 0 : 15),
    ),
  );
  const stops = [new Vector2(-1, 0), new Vector2(1, 0)];
  expect(planner(emptyRoom, 0.2, cells).plan(stops)).toEqual(stops);
  cells.add(voxel(0, 0));
  expectClear(planner(emptyRoom, 0.2, cells).plan(stops), 0.2, new Set([voxel(0, 0)]));
});
