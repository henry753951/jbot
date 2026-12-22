import { create } from "@bufbuild/protobuf";
import { expect, it } from "vitest";
import { RoutePreviewSchema } from "../../gen/proto/jbot/v1/spatial_pb";
import { assessRoute } from "./clearance";

function cell(x: number, y: number, z: number) {
  return (
    ((Math.floor(x * 20) + 1024) |
      ((Math.floor(y * 20) + 512) << 11) |
      ((Math.floor(z * 20) + 1024) << 21)) >>>
    0
  );
}

const route = create(RoutePreviewSchema, {
  bodyWidthM: 0.3,
  clearanceM: 0.2,
  path: [{ x: -1, y: -1 }, { y: -1 }, { x: 1, y: -1 }],
  blockedSegments: [1],
  unknownSegments: [0],
});

it("checks the swept corridor including voxel edges and ignores old annotations", () => {
  expect(assessRoute(route, new Set([cell(-0.49, -0.85, 0.21)]))).toEqual({
    blockedSegments: [0],
    unknownSegments: [1],
  });
  expect(assessRoute(route, new Set([cell(-0.49, -0.85, 0.27)]))).toEqual({
    blockedSegments: [],
    unknownSegments: [0, 1],
  });
});

it("checks physical width and both ends of a turn, even when clearance is smaller", () => {
  const wide = { ...route, bodyWidthM: 0.8 };
  expect(assessRoute(wide, new Set([cell(0, -0.9, -0.38)]))).toEqual({
    blockedSegments: [0, 1],
    unknownSegments: [],
  });
});

it("requires floor observations along the whole segment, excluding high and below-floor samples", () => {
  const cells = new Set([cell(0.5, -1, 0), cell(-0.5, 0, 0), cell(0.4, -1.1, 0)]);
  for (let x = -13; x < 3; x++)
    for (let z = -3; z < 3; z++) cells.add(cell((x + 0.25) / 10, -1, (z + 0.25) / 10));
  expect(assessRoute(route, cells)).toEqual({ blockedSegments: [], unknownSegments: [1] });
  cells.add(cell(0.4, -0.75, 0));
  expect(assessRoute(route, cells)).toEqual({ blockedSegments: [1], unknownSegments: [] });
});

it("checks diagonals and avoids filling in unobserved gaps", () => {
  const diagonal = { ...route, path: route.path.map((p) => ({ ...p, z: p.x })) };
  expect(assessRoute(diagonal, new Set([cell(0.8, -0.75, 0.8), cell(-0.9, -0.75, -0.1)]))).toEqual({
    blockedSegments: [1],
    unknownSegments: [0],
  });
  expect(assessRoute(route, new Set())).toEqual({ blockedSegments: [], unknownSegments: [0, 1] });
  expect(assessRoute({ ...route, clearanceM: NaN }, new Set())).toBeUndefined();
  expect(assessRoute({ ...route, path: [] }, new Set())).toBeUndefined();
});
