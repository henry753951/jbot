import { cornerRadius } from "./footprint";
import { isObstacleHeight, voxelReach } from "./voxelPlanner";
import type { RoutePreview } from "../../gen/proto/jbot/v1/spatial_pb";

export interface RouteAssessment {
  blockedSegments: number[];
  unknownSegments: number[];
}

// One 10 cm floor bin covers four 5 cm voxels. The stride exceeds the signed Z range.
function floorBin(x: number, z: number) {
  return (x >> 1) * 4096 + (z >> 1);
}

// A nearby floor sample is evidence of observation only, never a free-space measurement.
export function assessRoute(
  route: RoutePreview,
  cells: ReadonlySet<number>,
): RouteAssessment | undefined {
  const { path, bodyWidthM, clearanceM } = route;
  const level = path[0]?.y;
  const radius = Math.max(cornerRadius(bodyWidthM, route.bodyLengthM), clearanceM);
  if (
    level === undefined ||
    !Number.isFinite(level) ||
    path.length < 2 ||
    path.length > 512 ||
    !(radius > 0 && radius <= 1) ||
    bodyWidthM < 0 ||
    clearanceM < 0 ||
    path.some((p) => !(Math.abs(p.x) <= 52 && Math.abs(p.z) <= 52 && Math.abs(p.y - level) < 0.01))
  )
    return;

  const floor = new Set<number>(),
    obstacles = new Set<number>();
  for (const cell of cells) {
    const height = (((cell >>> 11) & 1023) - 511.5) / 20 - level;
    const x = (cell & 2047) - 1024,
      z = (cell >>> 21) - 1024;
    if (Math.abs(height) <= 0.05) floor.add(floorBin(x, z));
    // Count voxels overlapping the nominal 50 cm height, allowing for half a cell.
    else if (isObstacleHeight(height)) obstacles.add(x * 4096 + z);
  }

  // Test voxel centres against the swept disc, expanded by half a voxel diagonal.
  // Split long diagonals to keep work proportional to corridor length.
  const reach = voxelReach(radius);
  const blockedSegments: number[] = [],
    unknownSegments: number[] = [];
  let length = 0;
  for (const [i, a] of path.entries()) {
    const b = path[i + 1];
    if (!b) break;
    const dx = b.x - a.x,
      dz = b.z - a.z;
    const distance = Math.hypot(dx, dz);
    length += distance;
    if (length > 250) return;
    const steps = Math.max(1, Math.ceil(distance / 0.5));
    let missingFloor = !floor.size;
    let testedFloor = false;
    let blocked = false;
    for (let j = 0; j < steps && !blocked; j++) {
      const x0 = a.x + (dx * j) / steps,
        z0 = a.z + (dz * j) / steps;
      const x1 = a.x + (dx * (j + 1)) / steps,
        z1 = a.z + (dz * (j + 1)) / steps;
      const minX = Math.floor((Math.min(x0, x1) - reach) * 20),
        maxX = Math.floor((Math.max(x0, x1) + reach) * 20);
      const minZ = Math.floor((Math.min(z0, z1) - reach) * 20),
        maxZ = Math.floor((Math.max(z0, z1) + reach) * 20);
      for (let x = minX; x <= maxX && !blocked; x++) {
        for (let z = minZ; z <= maxZ; z++) {
          const px = (x + 0.5) / 20 - a.x,
            pz = (z + 0.5) / 20 - a.z;
          const t =
            distance === 0
              ? 0
              : Math.max(0, Math.min(1, (px * dx + pz * dz) / (distance * distance)));
          const squared = (px - t * dx) ** 2 + (pz - t * dz) ** 2;
          if (squared > reach * reach) continue;
          if (obstacles.has(x * 4096 + z)) {
            blocked = true;
            break;
          }
          if (!missingFloor && squared <= radius * radius) {
            testedFloor = true;
            missingFloor = !floor.has(floorBin(x, z));
          }
        }
      }
    }
    if (blocked) blockedSegments.push(i);
    else if (!testedFloor || missingFloor) unknownSegments.push(i);
  }
  return { blockedSegments, unknownSegments };
}
