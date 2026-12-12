import { Quaternion, Vector3 } from "three";

import type { Quaternion as PoseQuaternion } from "../../gen/proto/jbot/v1/common_pb";

const CAMERA_FORWARD = new Vector3(0, 0, -1);

/**
 * Yaw about +Y of the direction the phone camera looks, projected onto the
 * floor, whatever the phone's pitch or roll. Zero faces -Z.
 */
export function groundHeading({ x, y, z, w }: PoseQuaternion): number {
  const forward = CAMERA_FORWARD.clone().applyQuaternion(new Quaternion(x, y, z, w));
  return Math.atan2(-forward.x, -forward.z);
}
