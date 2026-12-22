import type { Quaternion, Vector3 } from "../../gen/proto/jbot/v1/common_pb";
import type { PhoneMount } from "../../gen/proto/jbot/v1/spatial_pb";
import type { CameraPose } from "../../scene/PhoneCamera";
import type { GroundPose } from "../../scene/RobotMarker";
import { groundHeading } from "./groundHeading";

/**
 * Where the robot's centre of rotation is and which way it faces, given the
 * phone pose and how the phone sits on the robot. Without a mount the phone is
 * taken to sit at the centre, facing forward.
 */
export function robotGroundPose(
  phone: { position: Vector3; orientation: Quaternion },
  mount: PhoneMount | undefined,
): GroundPose {
  const { forwardM = 0, leftM = 0, yawRad = 0 } = mount ?? {};
  const heading = groundHeading(phone.orientation) - yawRad;
  const sin = Math.sin(heading);
  const cos = Math.cos(heading);
  // Robot forward is (-sin, -cos) in (x, z) and robot left is (-cos, sin).
  return {
    x: phone.position.x + forwardM * sin + leftM * cos,
    z: phone.position.z + forwardM * cos - leftM * sin,
    heading,
  };
}

// Ignore tracking jitter only for drawing. Compare against the last accepted
// pose so even motion slower than 6 mm or 0.7 degrees per sample accumulates.
export function sameDisplayPose(
  last: CameraPose,
  { position, orientation }: { position: Vector3; orientation: Quaternion },
): boolean {
  const { x, y, z, w } = orientation;
  const q = last.quaternion;
  const dot = Math.abs(q.x * x + q.y * y + q.z * z + q.w * w);
  return (
    Math.hypot(
      position.x - last.position.x,
      position.y - last.position.y,
      position.z - last.position.z,
    ) < 0.006 && dot > Math.cos(0.012 / 2) * Math.hypot(x, y, z, w)
  );
}
