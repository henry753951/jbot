import { cornerRadius } from "./footprint";
import { create } from "@bufbuild/protobuf";
import { Vector2 } from "three";
import {
  RoutePreviewSchema,
  type RoomMap,
  type RoutePreview,
} from "../../gen/proto/jbot/v1/spatial_pb";
import { assessRoute } from "./clearance";
import { planner } from "./route";

export interface PlanRequest {
  map: RoomMap;
  route: RoutePreview;
  cells: ReadonlySet<number>;
  /** Go as close as possible when the last waypoint is out of reach. */
  approach?: boolean;
}

export function solve({ map, route, cells, approach }: PlanRequest) {
  const radius = Math.max(route.clearanceM, cornerRadius(route.bodyWidthM, route.bodyLengthM));
  const solver = planner(map, radius, cells);
  const line = solver.plan(
    route.waypoints.map((p) => new Vector2(p.x, p.z)),
    approach,
  );
  return create(RoutePreviewSchema, {
    roomId: map.id,
    waypoints: route.waypoints,
    bodyWidthM: route.bodyWidthM,
    bodyLengthM: route.bodyLengthM,
    clearanceM: radius,
    path: line.map((p) => ({ x: p.x, y: solver.level, z: p.y })),
    noRoute: !line.length && route.waypoints.length >= 2,
    blockedSegments: [],
    unknownSegments: [],
    depthCheck: 0n,
  });
}

// Recheck after a worker response because the phone may have sent more cells meanwhile.
export function checked(
  route: RoutePreview,
  cells: ReadonlySet<number> | undefined,
  stamp: bigint,
) {
  const assessment = cells?.size ? assessRoute(route, cells) : undefined;
  if (assessment?.blockedSegments.length || (route.path.length > 1 && cells?.size && !assessment))
    return;
  const unknown = assessment?.unknownSegments ?? route.path.slice(1).map((_, i) => i);
  return create(RoutePreviewSchema, {
    ...route,
    unknownSegments: unknown,
    blockedSegments: [],
    depthCheck: assessment || (route.noRoute && cells?.size) ? stamp : 0n,
  });
}

// Withdraw a newly blocked preview before starting a potentially expensive detour.
// A retained copy must not continue to look traversable on the phone during search.
export function withdrawn(route: RoutePreview) {
  return create(RoutePreviewSchema, {
    ...route,
    noRoute: true,
    path: [],
    depthCheck: 0n,
    blockedSegments: [],
    unknownSegments: [],
  });
}
