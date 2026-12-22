import { create } from "@bufbuild/protobuf";
import { expect, it } from "vitest";
import { SurfaceUpdateSchema } from "../../gen/proto/jbot/v1/spatial_pb";
import { Surface } from "./surface";

function update(
  revision: number,
  added: number[],
  snapshot = false,
  removed: number[] = [],
  sessionId = "a",
) {
  return create(SurfaceUpdateSchema, { sessionId, revision, added, removed, snapshot });
}

it("waits for a snapshot after a gap or session change and ignores duplicates", () => {
  const layer = new Surface();
  layer.apply(update(3, [1]));
  expect(layer.needsSnapshot).toBe(true);
  layer.apply(update(4, [1, 2], true));
  layer.apply(update(5, [3], false, [1]));
  layer.apply(update(5, [4]));
  expect([...layer.cells]).toEqual([2, 3]);
  layer.apply(update(7, [5]));
  expect(layer.cells.size).toBe(0);
  expect(layer.needsSnapshot).toBe(true);
  layer.apply(update(8, [6], true));
  layer.apply(update(9, [7], false, [], "b"));
  expect(layer.needsSnapshot).toBe(true);
  layer.apply(update(1, [8], true, [], "b"));
  expect(layer.needsSnapshot).toBe(true);
  layer.apply(update(10, [8], true, [], "b"));
  expect([...layer.cells]).toEqual([8]);
});

it("unpacks unsigned cell centres on both sides of the origin", () => {
  const layer = new Surface();
  layer.apply(update(1, [0x80100400, 0x7feffbff], true));
  const positions = new Float32Array(6);
  layer.write(positions);
  expect(positions).toEqual(new Float32Array([0.025, 0.025, 0.025, -0.025, -0.025, -0.025]));
});

it("refreshes only from a new revision and requires a new snapshot after expiry", () => {
  const layer = new Surface();
  layer.apply(update(1, [30], true), 0);
  expect(layer.apply(update(2, []), 2000)).toBe(false);
  expect(layer.isFresh(6000)).toBe(true);
  layer.apply(update(2, []), 7000);
  expect(layer.isFresh(7500)).toBe(false);
  expect(layer.apply(update(3, [31]), 7600)).toBe(true);
  expect(layer.needsSnapshot).toBe(true);
  expect(layer.cells.size).toBe(0);
  layer.apply(update(4, [32], true), 7800);
  expect(layer.isFresh(7801)).toBe(true);
  expect([...layer.cells]).toEqual([32]);
});

it("does not resurrect pre-gap geometry from delayed snapshots or retired sessions", () => {
  const layer = new Surface();
  layer.apply(update(1, [1], true), 0);
  expect(layer.apply(update(3, [3]), 100)).toBe(true);
  expect(layer.apply(update(4, [4]), 150)).toBe(false);
  expect(layer.apply(update(2, [2], true), 200)).toBe(false);
  expect(layer.needsSnapshot).toBe(true);
  expect(layer.cells.size).toBe(0);
  layer.apply(update(5, [2, 3, 4], true), 300);
  expect([...layer.cells]).toEqual([2, 3, 4]);
  layer.apply(update(1, [9], true, [], "b"), 400);
  layer.apply(update(6, [6], true), 500);
  expect([...layer.cells]).toEqual([9]);
  expect(layer.apply(update(1, [9], true, [], "b"), 6000)).toBe(true);
  expect(layer.needsSnapshot).toBe(true);
});

it("withholds renewal until this preview is checked against the latest cell set", () => {
  const layer = new Surface();
  layer.apply(update(1, [1], true), 0);
  expect(layer.activeCheck(123n, 100)).toBe(0n);
  layer.confirm(123n);
  expect(layer.activeCheck(124n, 100)).toBe(0n);
  layer.apply(update(2, []), 200);
  expect(layer.activeCheck(123n, 250)).toBe(123n);
  layer.apply(update(3, [2]), 300);
  expect(layer.activeCheck(123n, 300)).toBe(0n);
  layer.confirm(123n);
  expect(layer.activeCheck(123n, 310)).toBe(123n);
  expect(layer.activeCheck(123n, 5800)).toBe(0n);
  layer.apply(update(4, [2], true), 5900);
  expect(layer.activeCheck(123n, 5900)).toBe(0n);
});
