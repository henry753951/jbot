import { Vector3 } from "three";
import type { Matrix4 } from "three";

/**
 * Full angles in radians across the camera's local X and Y axes. For an
 * ARKit camera transform local X runs along the sensor's long side whatever
 * way the phone is held, so `x` is the long-side field of view.
 */
export interface FieldOfView {
  x: number;
  y: number;
}

/**
 * The four corners of the cross-section `depth` metres in front of a pinhole
 * camera, in its own frame: +Y up, looking along -Z. Counter-clockwise seen
 * from the camera, starting bottom left.
 */
export function viewRectangle({ x, y }: FieldOfView, depth: number): Vector3[] {
  const halfWidth = depth * Math.tan(x / 2);
  const halfHeight = depth * Math.tan(y / 2);
  return [
    new Vector3(-halfWidth, -halfHeight, -depth),
    new Vector3(halfWidth, -halfHeight, -depth),
    new Vector3(halfWidth, halfHeight, -depth),
    new Vector3(-halfWidth, halfHeight, -depth),
  ];
}

/**
 * The edges of the view between `near` and `far` metres: four along the
 * corners and the two end rectangles. With `near` 0 the corner edges meet at
 * the lens.
 */
export function viewEdges(fov: FieldOfView, near: number, far: number): [Vector3, Vector3][] {
  const front = viewRectangle(fov, near);
  const back = viewRectangle(fov, far);
  const edges: [Vector3, Vector3][] = [];
  for (let i = 0; i < 4; i++) {
    const next = (i + 1) % 4;
    const [a, b, c, d] = [front[i], back[i], back[next], front[next]];
    if (!a || !b || !c || !d) continue;
    edges.push([a, b], [b, c]);
    if (near > 0) edges.push([a, d]);
  }
  return edges;
}

/** Floor points as (x, z) pairs. */
export type FloorPolygon = [number, number][];

/**
 * Where the view, `range` metres deep, meets the floor at height `level`: the
 * cross-section of the view pyramid with that plane, in room (x, z). Empty
 * when the camera sees no floor within range. `toRoom` maps the camera frame
 * to the room frame (the camera's world matrix).
 */
export function floorSection(
  fov: FieldOfView,
  range: number,
  toRoom: Matrix4,
  level: number,
): FloorPolygon {
  const points: FloorPolygon = [];
  for (const [from, to] of viewEdges(fov, 0, range)) {
    const a = from.clone().applyMatrix4(toRoom);
    const b = to.clone().applyMatrix4(toRoom);
    const da = a.y - level;
    const db = b.y - level;
    if (da === 0) points.push([a.x, a.z]);
    if (da * db < 0) {
      const t = da / (da - db);
      points.push([a.x + (b.x - a.x) * t, a.z + (b.z - a.z) * t]);
    }
  }
  return convexHull(points);
}

// Andrew's monotone chain. The hull winds clockwise in (x, z), which is
// counter-clockwise seen from above because +Z points toward the viewer.
export function convexHull(points: FloorPolygon): FloorPolygon {
  const sorted = [...points].sort((a, b) => a[0] - b[0] || a[1] - b[1]);
  if (sorted.length < 3) return sorted;
  const cross = (o: [number, number], a: [number, number], b: [number, number]) =>
    (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0]);
  const half = (input: FloorPolygon) => {
    const chain: FloorPolygon = [];
    for (const point of input) {
      for (;;) {
        const a = chain[chain.length - 2];
        const b = chain[chain.length - 1];
        if (a === undefined || b === undefined || cross(a, b, point) < -1e-12) break;
        chain.pop();
      }
      chain.push(point);
    }
    chain.pop();
    return chain;
  };
  return [...half(sorted), ...half(sorted.reverse())];
}
