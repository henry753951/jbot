import { Vector2 } from "three";

export function isObstacleHeight(height: number) {
  return height > 0.05 && height <= 0.525;
}

export function voxelReach(radius: number) {
  return radius + Math.SQRT2 / 40;
}

/** Project the snapshot once. Vertical stacks at the same XZ occupy a single column. */
export function voxelCollision(cells: ReadonlySet<number>, level: number, radius: number) {
  const buckets = new Map<number, Vector2[]>();
  const columns = new Set<number>();
  for (const cell of cells) {
    if (!isObstacleHeight((((cell >>> 11) & 1023) - 511.5) / 20 - level)) continue;
    const column = cell & 0xffe007ff;
    if (columns.has(column)) continue;
    columns.add(column);
    const x = ((cell & 2047) - 1023.5) / 20,
      z = ((cell >>> 21) - 1023.5) / 20;
    const key = Math.floor(x * 4) * 1024 + Math.floor(z * 4);
    const bucket = buckets.get(key);
    const p = new Vector2(x, z);
    if (bucket) bucket.push(p);
    else buckets.set(key, [p]);
  }
  if (!buckets.size) return;

  const reach = voxelReach(radius);
  return (a: Vector2, b: Vector2) => {
    const dx = b.x - a.x,
      dz = b.y - a.y,
      squared = dx * dx + dz * dz;
    // Short bounding boxes avoid scanning the whole room for a diagonal shortcut.
    const count = Math.max(1, Math.ceil(Math.sqrt(squared) * 2));
    for (let i = 0; i < count; i++) {
      const x0 = a.x + (dx * i) / count,
        z0 = a.y + (dz * i) / count;
      const x1 = a.x + (dx * (i + 1)) / count,
        z1 = a.y + (dz * (i + 1)) / count;
      const left = Math.floor((Math.min(x0, x1) - reach) * 4),
        right = Math.floor((Math.max(x0, x1) + reach) * 4);
      const bottom = Math.floor((Math.min(z0, z1) - reach) * 4),
        top = Math.floor((Math.max(z0, z1) + reach) * 4);
      for (let x = left; x <= right; x++)
        for (let z = bottom; z <= top; z++) {
          const bucket = buckets.get(x * 1024 + z);
          if (!bucket) continue;
          for (const p of bucket) {
            const px = p.x - a.x,
              pz = p.y - a.y;
            const t = squared === 0 ? 0 : Math.max(0, Math.min(1, (px * dx + pz * dz) / squared));
            if ((px - t * dx) ** 2 + (pz - t * dz) ** 2 <= reach * reach) return true;
          }
        }
    }
    return false;
  };
}

/** A shorter move is not worth looking again from. */
const MIN_APPROACH_M = 0.15;

interface Node {
  x: number;
  z: number;
  p: Vector2;
  cost: number;
  parent?: Node;
}

/** Eight-neighbour A* with integer costs. Every edge and shortcut checks the full swept disc.
 * With `approach`, a goal that cannot be reached gives the way to the closest spot instead. */
export function voxelDetour(
  start: Vector2,
  goal: Vector2,
  clear: (a: Vector2, b: Vector2) => boolean,
  budget: { remaining: number },
  approach = false,
) {
  const step = 0.08;
  const targetX = Math.round((goal.x - start.x) / step),
    targetZ = Math.round((goal.y - start.y) / step);
  const open = new Map<number, Node[]>();
  const best = new Map<number, number>();
  let minimum = Infinity;
  function enqueue(node: Node) {
    const x = Math.abs(node.x - targetX),
      z = Math.abs(node.z - targetZ);
    const score = node.cost + 10 * Math.max(x, z) + 4 * Math.min(x, z);
    const queue = open.get(score);
    if (queue) queue.push(node);
    else open.set(score, [node]);
    best.set(node.x * 32768 + node.z, node.cost);
    minimum = Math.min(minimum, score);
  }
  function trace(end: Vector2, from: Node) {
    const path = [end];
    let anchor = end;
    for (let current = from; current.parent; current = current.parent) {
      if (!clear(current.parent.p, anchor)) {
        path.push(current.p);
        anchor = current.p;
      }
    }
    path.push(start);
    return path.reverse();
  }
  let closest: Node = { x: 0, z: 0, p: start, cost: 0 };
  enqueue(closest);
  while (open.size && budget.remaining > 0) {
    const bucket = open.get(minimum);
    if (!bucket) {
      minimum++;
      continue;
    }
    const node = bucket.pop();
    if (!bucket.length) open.delete(minimum);
    if (!node || node.cost !== best.get(node.x * 32768 + node.z)) continue;
    budget.remaining--;
    if (node.p.distanceToSquared(goal) < closest.p.distanceToSquared(goal)) closest = node;
    if (node.p.distanceToSquared(goal) <= 4 * step * step && clear(node.p, goal)) {
      return trace(goal, node);
    }
    for (let dx = -1; dx <= 1; dx++)
      for (let dz = -1; dz <= 1; dz++) {
        const x = node.x + dx,
          z = node.z + dz;
        const cost = node.cost + (dx && dz ? 14 : 10);
        if (cost >= (best.get(x * 32768 + z) ?? Infinity)) continue;
        const p = new Vector2(start.x + x * step, start.y + z * step);
        if (clear(node.p, p)) enqueue({ x, z, p, cost, parent: node });
      }
  }
  return approach && closest.p.distanceTo(start) > MIN_APPROACH_M ? trace(closest.p, closest) : [];
}
