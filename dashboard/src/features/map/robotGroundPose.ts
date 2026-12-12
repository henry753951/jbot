import type { Quaternion, Vector3 } from "../../gen/proto/jbot/v1/common_pb";
import type { PhoneMount } from "../../gen/proto/jbot/v1/spatial_pb";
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
