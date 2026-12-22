import { Box3, MathUtils, Vector3 } from "three";

import type { RoomMap } from "../../gen/proto/jbot/v1/spatial_pb";
import { placement } from "../../scene/roomGeometry";

export type CameraView = "orbit" | "top";

export const DEFAULT_FRAMING = new Box3(new Vector3(-0.92, 0, -0.92), new Vector3(0.92, 0.3, 0.92));

function corners(bounds: Box3) {
  const points = [];
  for (const x of [bounds.min.x, bounds.max.x])
    for (const y of [bounds.min.y, bounds.max.y])
      for (const z of [bounds.min.z, bounds.max.z]) points.push(new Vector3(x, y, z));
  return points;
}

export function roomFraming(map: RoomMap) {
  const bounds = new Box3();
  for (const item of [...map.surfaces, ...map.objects]) {
    if (!item.size || !(item.size.x > 0 && item.size.y > 0)) continue;
    const { position, quaternion } = placement(item);
    const { x, y, z } = item.size;
    const half = new Vector3(x, y, z).multiplyScalar(0.5);
    for (const point of corners(new Box3(half.clone().negate(), half))) {
      bounds.expandByPoint(point.applyQuaternion(quaternion).add(position));
    }
  }
  return bounds.isEmpty() ? DEFAULT_FRAMING : bounds;
}

/** Fit each corner against both frustum axes, accounting for depth along the view ray. */
export function placeCamera(bounds: Box3, view: CameraView, aspect: number) {
  const top = view === "top";
  const direction = top ? new Vector3(0, 1, 0.0001) : new Vector3(0.52, 0.93, 0.8);
  direction.normalize();
  const right = new Vector3(direction.z, 0, -direction.x).normalize();
  const up = new Vector3().crossVectors(direction, right);
  const target = bounds.getCenter(new Vector3());
  const fov = top ? 9 : 38;
  const tan = Math.tan(MathUtils.degToRad(fov / 2));
  let distance = 0.45 / tan;
  for (const point of corners(bounds)) {
    point.sub(target);
    const span = Math.max(Math.abs(point.dot(right)) / aspect, Math.abs(point.dot(up)));
    distance = Math.max(distance, point.dot(direction) + (span * 1.12 + 0.08) / tan);
  }
  return { direction, target, distance, fov };
}
