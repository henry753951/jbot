import type { FieldOfView } from "../../scene/frustum";
import { topics, useTopicSelector } from "../../sync";
import { frameFieldOfView, IPHONE_WIDE_CAMERA_FOV, sameFieldOfView } from "./cameraFov";

/**
 * The phone camera's field of view, measured from `camera/frame` intrinsics
 * when frames are flowing and the iPhone wide camera's otherwise.
 *
 * Share the picture's subscription so measuring the lens never keeps video running.
 */
export function useCameraFov(isActive: boolean): { fov: FieldOfView; isDefault: boolean } {
  const measured = useTopicSelector(
    topics.cameraFrame,
    (frame) => (frame === undefined ? undefined : frameFieldOfView(frame)),
    { isEqual: sameFieldOfView, isSubscribed: isActive },
  );
  return measured === undefined
    ? { fov: IPHONE_WIDE_CAMERA_FOV, isDefault: true }
    : { fov: measured, isDefault: false };
}
