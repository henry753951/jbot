import { Vector2, Vector3 } from "three";
import { SurfaceKind } from "../../gen/proto/jbot/v1/spatial_pb";
import type { RoomMap } from "../../gen/proto/jbot/v1/spatial_pb";
import { buildWalls, placement, floorLevel } from "../../scene/roomGeometry";
import { voxelCollision, voxelDetour } from "./voxelPlanner";

interface Rect {
  center: Vector2;
  axis: Vector2;
  x: number;
  z: number;
}

function local(r: Rect, p: Vector2) {
  const x = p.x - r.center.x,
    z = p.y - r.center.y;
  return new Vector2(r.axis.x * x + r.axis.y * z, r.axis.x * z - r.axis.y * x);
}

// Clip a segment to a rectangle in its own frame. The result is in segment fractions.
function interval(r: Rect, a: Vector2, b: Vector2) {
  const start = local(r, a),
    end = local(r, b);
  let lo = 0,
    hi = 1;
  for (const key of ["x", "y"] as const) {
    const extent = key === "x" ? r.x : r.z;
    const d = end[key] - start[key];
    if (d === 0) {
      if (Math.abs(start[key]) > extent) return;
      continue;
    }
    const t1 = (-extent - start[key]) / d,
      t2 = (extent - start[key]) / d;
    lo = Math.max(lo, Math.min(t1, t2));
    hi = Math.min(hi, Math.max(t1, t2));
    if (lo > hi) return;
  }
  return { lo, hi };
}

/** A small indoor visibility graph. The circular envelope covers a pivot at any yaw.
 * Keep doors blocked because the room snapshot cannot prove they are open. */
export function planner(room: RoomMap, radius: number, cells?: ReadonlySet<number>) {
  const level = floorLevel(room.surfaces);
  const unavailable = {
    hasFloor: false,
    level: Number.isFinite(level) ? level : 0,
    plan: (): Vector2[] => [],
    settle: (p: Vector2) => p,
  };
  if (!Number.isFinite(radius) || radius <= 0 || (cells?.size && radius > 1)) return unavailable;
  for (const item of [...room.surfaces, ...room.objects]) {
    const p = item.pose?.position,
      q = item.pose?.orientation,
      size = item.size;
    if (
      !p ||
      !q ||
      !size ||
      ![p.x, p.y, p.z, q.x, q.y, q.z, q.w, size.x, size.y, size.z].every(Number.isFinite) ||
      Math.hypot(q.x, q.y, q.z, q.w) === 0 ||
      size.x <= 0 ||
      size.y <= 0 ||
      ("kind" in item ? size.z < 0 : size.z <= 0)
    )
      return unavailable;
    // A single XZ projection cannot represent ramps, stacked floors or tilted boxes.
    if ("kind" in item && !(item.kind in SurfaceKind)) return unavailable;
    const floor = "kind" in item && item.kind === SurfaceKind.FLOOR;
    const up = (floor ? new Vector3(0, 0, 1) : new Vector3(0, 1, 0)).applyQuaternion(
      placement(item).quaternion,
    );
    if (Math.abs(up.y) < 0.999999 || (floor && Math.abs(p.y - level) > 0.02)) return unavailable;
  }
  const floors: Rect[] = [],
    obstacles: Rect[] = [];
  for (const floor of room.surfaces) {
    if (
      floor.kind !== SurfaceKind.FLOOR ||
      !floor.size ||
      Math.min(floor.size.x, floor.size.y) <= radius * 2
    )
      continue;
    const { position, quaternion } = placement(floor);
    const axis = new Vector3(1, 0, 0).applyQuaternion(quaternion);
    floors.push({
      center: new Vector2(position.x, position.z),
      axis: new Vector2(axis.x, axis.z).normalize(),
      x: floor.size.x / 2 - radius,
      z: floor.size.y / 2 - radius,
    });
  }
  if (!floors.length) return unavailable;
  for (const wall of buildWalls(room.surfaces)) {
    const axis = new Vector3(1, 0, 0).applyQuaternion(wall.quaternion);
    const pieces = [
      ...wall.panels,
      ...wall.apertures.filter((a) => a.kind !== SurfaceKind.OPENING),
    ];
    for (const part of pieces) {
      if (wall.position.y + part.bottom > level + 0.5) continue;
      const center = wall.position.clone().addScaledVector(axis, (part.left + part.right) / 2);
      obstacles.push({
        center: new Vector2(center.x, center.z),
        axis: new Vector2(axis.x, axis.z).normalize(),
        x: (part.right - part.left) / 2 + radius,
        z: radius + 0.02,
      });
    }
  }
  for (const item of room.objects) {
    // Chairs move. Where live depth is on, it says where they are now.
    if (!item.size || (cells?.size && item.category === "chair")) continue;
    const { position, quaternion } = placement(item);
    const axis = new Vector3(1, 0, 0).applyQuaternion(quaternion);
    obstacles.push({
      center: new Vector2(position.x, position.z),
      axis: new Vector2(axis.x, axis.z).normalize(),
      x: item.size.x / 2 + radius,
      z: item.size.z / 2 + radius,
    });
  }
  const hitsVoxel = cells?.size ? voxelCollision(cells, level, radius) : undefined;
  function clear(a: Vector2, b: Vector2) {
    if (
      (hitsVoxel && Math.max(Math.abs(a.x), Math.abs(a.y), Math.abs(b.x), Math.abs(b.y)) > 52) ||
      a.distanceToSquared(b) > 50 ** 2 ||
      hitsVoxel?.(a, b) ||
      obstacles.some((r) => interval(r, a, b))
    )
      return false;
    // The complete segment must be covered, including gaps smaller than a sample step.
    const spans = [];
    for (const floor of floors) {
      const span = interval(floor, a, b);
      if (!span) continue;
      if (span.lo === 0 && span.hi === 1) return true;
      spans.push(span);
    }
    let covered = 0;
    for (const span of spans.sort((u, v) => u.lo - v.lo)) {
      if (span.lo > covered) return false;
      covered = Math.max(covered, span.hi);
    }
    return covered === 1;
  }
  function leg(a: Vector2, b: Vector2, budget: { remaining: number }, approach: boolean) {
    if (a.distanceToSquared(b) > 50 ** 2) return [];
    if (clear(a, b)) return [a, b];
    if (hitsVoxel) return voxelDetour(a, b, clear, budget, approach);
    // Bound the graph, never the collision checks. Try the shortest detours first.
    const candidates = [];
    for (const r of obstacles) {
      for (const x of [-1, 1])
        for (const z of [-1, 1]) {
          const p = r.center
            .clone()
            .addScaledVector(r.axis, x * (r.x + 0.04))
            .addScaledVector(new Vector2(-r.axis.y, r.axis.x), z * (r.z + 0.04));
          candidates.push({ p, cost: a.distanceTo(p) + p.distanceTo(b) });
        }
    }
    const corners: Vector2[] = [];
    for (const { p } of candidates.sort((u, v) => u.cost - v.cost).slice(0, 320)) {
      if (clear(p, p)) corners.push(p);
      if (corners.length === 128) break;
    }
    const nodes = [a, b, ...corners],
      open = new Set([a]),
      cost = new Map([[a, 0]]),
      parent = new Map<Vector2, Vector2>();
    while (open.size) {
      let best = a,
        score = Infinity;
      for (const p of open) {
        const estimate = (cost.get(p) ?? Infinity) + p.distanceTo(b);
        if (estimate < score) {
          score = estimate;
          best = p;
        }
      }
      if (best === b) {
        const path = [b];
        let previous = parent.get(b);
        while (previous) {
          path.unshift(previous);
          previous = parent.get(previous);
        }
        return path;
      }
      open.delete(best);
      for (const p of nodes) {
        const next = (cost.get(best) ?? Infinity) + best.distanceTo(p);
        if (next >= (cost.get(p) ?? Infinity) || !clear(best, p)) continue;
        parent.set(p, best);
        cost.set(p, next);
        open.add(p);
      }
    }
    return [];
  }
  /** With `approach`, the last point may be out of reach under live depth; the path then
   * ends at the closest spot to it. */
  function plan(points: Vector2[], approach = false) {
    const first = points[0];
    if (
      !first ||
      points.length > 24 ||
      points.some(
        (p) =>
          !Number.isFinite(p.x) ||
          !Number.isFinite(p.y) ||
          (!(approach && p === points.at(-1)) && !clear(p, p)),
      )
    )
      return [];
    const path = [first];
    const budget = { remaining: 12000 };
    for (const [i, b] of points.entries()) {
      const a = points[i - 1];
      if (!a) continue;
      if (a.distanceTo(b) < 0.05) return [];
      const section = leg(a, b, budget, approach && b === points.at(-1));
      if (!section.length) return [];
      for (const [j, p] of section.entries()) {
        const prev = section[j - 1],
          next = section[j + 1];
        if (!prev) continue;
        if (!next) {
          path.push(p);
          continue;
        }
        // Round only intermediate detours. A tight corner stays a pivot.
        const start = p.clone().lerp(prev, Math.min(0.35, 0.16 / p.distanceTo(prev)));
        const end = p.clone().lerp(next, Math.min(0.35, 0.16 / p.distanceTo(next)));
        const arc = Array.from({ length: 7 }, (_, k) => {
          const t = k / 6;
          return start.clone().lerp(p, t).lerp(p.clone().lerp(end, t), t);
        });
        if (arc.every((q, k) => clear(arc[k - 1] ?? q, q))) path.push(...arc);
        else path.push(p);
      }
      if (path.length > 512) return [];
    }
    // At an explicit bend use a shared tangent on both sides of the waypoint.
    // Keep the original straight pieces where the curve would clip a corner.
    const tangents = path.map((p, i) => {
      const prev = path[i - 1],
        next = path[i + 1];
      if (!prev || !next || !points.includes(p)) return;
      const incoming = p.clone().sub(prev).normalize();
      const outgoing = next.clone().sub(p).normalize();
      if (Math.abs(incoming.dot(outgoing)) > 0.99999) return;
      return incoming.add(outgoing).normalize();
    });
    const smooth: Vector2[] = [first];
    for (const [i, end] of path.entries()) {
      const start = path[i - 1];
      if (!start) continue;
      const from = tangents[i - 1],
        to = tangents[i];
      if (!from && !to) {
        smooth.push(end);
        continue;
      }
      const d = Math.min(0.15, start.distanceTo(end) / 3);
      const straight = end.clone().sub(start).normalize();
      const c1 = start.clone().addScaledVector(from ?? straight, d);
      const c2 = end.clone().addScaledVector(to ?? straight, -d);
      const curve = Array.from({ length: 12 }, (_, j) => {
        const t = (j + 1) / 12,
          u = 1 - t;
        return start
          .clone()
          .multiplyScalar(u ** 3)
          .addScaledVector(c1, 3 * t * u * u)
          .addScaledVector(c2, 3 * t * t * u)
          .addScaledVector(end, t ** 3);
      });
      if (curve.every((p, k) => clear(curve[k - 1] ?? start, p))) smooth.push(...curve);
      else smooth.push(end);
    }
    const result = smooth.length <= 512 ? smooth : path;
    // Recheck the float32 coordinates delivered to viewers, including arc joins.
    if (hitsVoxel) {
      const wire = result.map((p) => new Vector2(Math.fround(p.x), Math.fround(p.y)));
      if (!wire.every((p, i) => clear(wire[i - 1] ?? p, p))) return [];
    }
    return result;
  }
  /** `p`, or the closest spot within 12 cm that has clearance: a robot that hugs a
   * corner a little too closely can still plan its way on from there. */
  function settle(p: Vector2) {
    for (let reach = 0; reach <= 0.121; reach += 0.03)
      for (let i = 0; i < (reach ? 16 : 1); i++) {
        const angle = (i * Math.PI) / 8;
        const q = new Vector2(p.x + reach * Math.cos(angle), p.y + reach * Math.sin(angle));
        if (clear(q, q)) return q;
      }
    return p;
  }
  return { plan, settle, level, hasFloor: true };
}
