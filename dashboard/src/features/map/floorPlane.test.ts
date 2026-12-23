import { expect, it } from "vitest";

import { levelCells } from "./floorPlane";
import { isObstacleHeight } from "./voxelPlanner";

const LEVEL = -1.35;
const pack = (x: number, y: number, z: number) =>
  ((Math.floor(x * 20) + 1024) |
    ((Math.floor(y * 20) + 512) << 11) |
    ((Math.floor(z * 20) + 1024) << 21)) >>>
  0;
const obstacles = (cells: ReadonlySet<number>) =>
  [...cells].filter((key) => isObstacleHeight((((key >>> 11) & 1023) - 511.5) / 20 - LEVEL));

/** A 2 m square of floor as the phone sees it: 9 cm high and tilted 1.5 degrees. */
function seenFloor() {
  const cells = new Set<number>();
  for (let x = -1; x < 1; x += 0.05)
    for (let z = -1; z < 1; z += 0.05) cells.add(pack(x, LEVEL + 0.09 + 0.026 * x, z));
  return cells;
}

it("puts a raised and tilted floor back at the map's level", () => {
  const seen = seenFloor();
  expect(obstacles(seen).length).toBeGreaterThan(1000);
  expect(obstacles(levelCells(seen, LEVEL))).toEqual([]);
});

it("does not take 3 cm of depth noise on the floor for obstacles", () => {
  const seen = seenFloor();
  for (let x = -1; x < 1; x += 0.05)
    for (let z = -1; z < 1; z += 0.25) seen.add(pack(x, LEVEL + 0.09 + 0.026 * x + 0.03, z));
  expect(obstacles(levelCells(seen, LEVEL))).toEqual([]);
});

it("keeps a low box on that floor an obstacle", () => {
  const seen = seenFloor();
  const floorCells = seen.size;
  for (let x = 0.3; x < 0.6; x += 0.05)
    for (let z = 0; z < 0.3; z += 0.05) seen.add(pack(x, LEVEL + 0.09 + 0.026 * x + 0.13, z));
  expect(obstacles(levelCells(seen, LEVEL))).toHaveLength(seen.size - floorCells);
});

it("changes nothing without enough floor in view", () => {
  const wall = new Set([0.1, 0.3, 0.5, 0.9].map((y) => pack(1, LEVEL + y, 0)));
  expect(levelCells(wall, LEVEL)).toBe(wall);
});
