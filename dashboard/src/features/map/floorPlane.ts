/** Cells this far from the map's floor can still be the floor. */
const SEARCH_BELOW_M = 0.15;
const SEARCH_ABOVE_M = 0.25;
const INLIER_M = 0.045;
/** Where the floor lies near the edge of a 5 cm cell, noise lifts parts of it into the next
 * one, so a cell this close above the floor is the floor. Lower things go unseen. */
const FLOOR_THICKNESS_M = 0.065;
const MIN_FLOOR_CELLS = 60;
const MAX_SLOPE = Math.tan((4 * Math.PI) / 180);

interface Cell {
  x: number;
  z: number;
  height: number;
}

function unpack(key: number, level: number): Cell {
  return {
    x: ((key & 2047) - 1023.5) / 20,
    z: ((key >>> 21) - 1023.5) / 20,
    height: (((key >>> 11) & 1023) - 511.5) / 20 - level,
  };
}

/**
 * Live depth cells moved vertically so the floor the phone sees lies at the
 * map's floor `level`. Relocalizing leaves the two up to about 10 cm and a
 * degree or two apart, enough for the whole floor to look like an obstacle.
 * Without a clear floor plane the cells are returned as they are.
 */
export function levelCells(cells: ReadonlySet<number>, level: number): ReadonlySet<number> {
  const candidates: Cell[] = [];
  for (const key of cells) {
    const cell = unpack(key, level);
    if (cell.height > -SEARCH_BELOW_M && cell.height < SEARCH_ABOVE_M) candidates.push(cell);
  }
  const plane = fitFloor(candidates);
  if (!plane) return cells;
  const levelled = new Set<number>();
  for (const key of cells) {
    const { x, z, height } = unpack(key, level);
    const above = height - plane(x, z);
    const isFloor = above > -FLOOR_THICKNESS_M && above < FLOOR_THICKNESS_M;
    const y = Math.floor((level + (isFloor ? 0 : above)) * 20) + 512;
    if (y >= 0 && y < 1024) levelled.add(((key & 0xffe007ff) | (y << 11)) >>> 0);
  }
  return levelled;
}

function fitFloor(cells: readonly Cell[]): ((x: number, z: number) => number) | undefined {
  // Start from the fullest 10 cm band, so furniture edges do not tilt the first fit.
  let base = 0;
  let most = 0;
  for (let low = -SEARCH_BELOW_M; low <= SEARCH_ABOVE_M - 0.1; low += 0.025) {
    const count = cells.filter((c) => c.height >= low && c.height < low + 0.1).length;
    if (count > most) {
      most = count;
      base = low + 0.05;
    }
  }
  let plane: (x: number, z: number) => number = () => base;
  let within = 0.06;
  for (let pass = 0; pass < 6; pass++) {
    const floor = cells.filter((c) => Math.abs(c.height - plane(c.x, c.z)) < within);
    if (floor.length < MIN_FLOOR_CELLS) return;
    const next = leastSquares(floor);
    if (!next) return;
    plane = next;
    within = INLIER_M;
  }
  return plane;
}

function leastSquares(cells: readonly Cell[]) {
  const mean = (pick: (c: Cell) => number) => cells.reduce((s, c) => s + pick(c), 0) / cells.length;
  const x0 = mean((c) => c.x);
  const z0 = mean((c) => c.z);
  const h0 = mean((c) => c.height);
  const xx = mean((c) => (c.x - x0) ** 2);
  const zz = mean((c) => (c.z - z0) ** 2);
  const xz = mean((c) => (c.x - x0) * (c.z - z0));
  const xh = mean((c) => (c.x - x0) * (c.height - h0));
  const zh = mean((c) => (c.z - z0) * (c.height - h0));
  const det = xx * zz - xz ** 2;
  // A narrow strip of floor gives a height but no reliable tilt.
  const flat = det < 1e-3;
  const a = flat ? 0 : (xh * zz - zh * xz) / det;
  const b = flat ? 0 : (zh * xx - xh * xz) / det;
  if (Math.hypot(a, b) > MAX_SLOPE) return;
  return (x: number, z: number) => h0 + a * (x - x0) + b * (z - z0);
}
