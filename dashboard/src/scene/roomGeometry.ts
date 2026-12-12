import { MathUtils, Quaternion, Vector3 } from "three";

import { SurfaceKind } from "../gen/proto/jbot/v1/spatial_pb";
import type { RoomObject, RoomSurface } from "../gen/proto/jbot/v1/spatial_pb";

export function placement({ pose }: RoomSurface | RoomObject) {
  const p = pose?.position;
  const q = pose?.orientation;
  return {
    position: new Vector3(p?.x, p?.y, p?.z),
    quaternion: new Quaternion(q?.x, q?.y, q?.z, q?.w).normalize(),
  };
}

export function floorLevel(surfaces: readonly RoomSurface[]) {
  const floor = surfaces.find((s) => s.kind === SurfaceKind.FLOOR && s.pose?.position);
  if (floor?.pose?.position) return floor.pose.position.y;
  const bases = surfaces.flatMap(({ kind, pose, size }) =>
    kind === SurfaceKind.WALL && pose?.position && size && size.y > 0
      ? [pose.position.y - size.y / 2]
      : [],
  );
  bases.sort((a, b) => a - b);
  return bases[Math.floor(bases.length / 2)] ?? 0;
}

interface Rect {
  left: number;
  right: number;
  bottom: number;
  top: number;
}

interface Aperture extends Rect {
  kind: SurfaceKind;
}

export interface Wall {
  position: Vector3;
  quaternion: Quaternion;
  normal: Vector3;
  width: number;
  height: number;
  panels: Rect[];
  apertures: Aperture[];
}

function intersection(a: Rect, b: Rect) {
  const left = Math.max(a.left, b.left);
  const right = Math.min(a.right, b.right);
  const bottom = Math.max(a.bottom, b.bottom);
  const top = Math.min(a.top, b.top);
  if (right <= left || top <= bottom) return;
  return { left, right, bottom, top };
}

function subtract(panel: Rect, hole: Rect) {
  const cut = intersection(panel, hole);
  if (!cut) return [panel];
  return [
    { ...panel, right: cut.left },
    { ...panel, left: cut.right },
    { ...cut, bottom: panel.bottom, top: cut.bottom },
    { ...cut, bottom: cut.top, top: panel.top },
  ].filter((r) => r.right > r.left && r.top > r.bottom);
}

/** Walls use local XY, with the origin at the foot. A scan may report either face normal. */
export function buildWalls(surfaces: readonly RoomSurface[]): Wall[] {
  const walls: Wall[] = [];
  const insets: Wall[] = [];
  for (const surface of surfaces) {
    const { x: width = 0, y: height = 0 } = surface.size ?? {};
    if (!(width > 0 && height > 0) || surface.kind === SurfaceKind.FLOOR) continue;
    const { position, quaternion } = placement(surface);
    if (new Vector3(0, 1, 0).applyQuaternion(quaternion).y < 0)
      quaternion.multiply(new Quaternion(0, 0, 1, 0));
    position.add(new Vector3(0, -height / 2, 0).applyQuaternion(quaternion));
    const normal = new Vector3(0, 0, 1).applyQuaternion(quaternion);
    const rect = { left: -width / 2, right: width / 2, bottom: 0, top: height };
    const base = { position, quaternion, normal, width, height };
    if (surface.kind === SurfaceKind.WALL || surface.kind === SurfaceKind.UNSPECIFIED) {
      walls.push({ ...base, panels: [rect], apertures: [] });
    } else {
      insets.push({ ...base, panels: [], apertures: [{ ...rect, kind: surface.kind }] });
    }
  }
  const standalone: Wall[] = [];
  for (const inset of insets) {
    let matched = false;
    for (const wall of walls) {
      if (Math.abs(inset.normal.dot(wall.normal)) < 0.99) continue;
      const local = inset.position
        .clone()
        .sub(wall.position)
        .applyQuaternion(wall.quaternion.clone().invert());
      if (Math.abs(local.z) > 0.08) continue;
      const cut = intersection(
        { left: -wall.width / 2, right: wall.width / 2, bottom: 0, top: wall.height },
        {
          left: local.x - inset.width / 2,
          right: local.x + inset.width / 2,
          bottom: local.y,
          top: local.y + inset.height,
        },
      );
      const aperture = inset.apertures[0];
      if (!cut || !aperture) continue;
      wall.panels = wall.panels.flatMap((panel) => subtract(panel, cut));
      wall.apertures.push({ ...cut, kind: aperture.kind });
      matched = true;
    }
    if (!matched) standalone.push(inset);
  }
  return walls.concat(standalone);
}

/** Signed distances to the wall plane make cutaways independent of scan winding. */
export function wallScale(wall: Wall, camera: Vector3, target: Vector3) {
  const plane = wall.position.dot(wall.normal);
  const focus = target.dot(wall.normal) - plane;
  const eye = camera.dot(wall.normal) - plane;
  const tilt = (camera.y - target.y) / Math.max(0.001, camera.distanceTo(target));
  const block =
    MathUtils.smoothstep(-eye * Math.sign(focus), 0, 0.65) *
    MathUtils.smoothstep(Math.abs(focus), 0, 0.22);
  const plan = MathUtils.smoothstep(tilt, 0.94, 0.997);
  return MathUtils.lerp(1, Math.min(1, 0.12 / wall.height), Math.max(plan, block));
}
