import { InferenceBackend } from "../../gen/proto/jbot/v1/perception_pb";
import type { FieldOfView } from "../../scene/frustum";
import { topics, useTopicSelector } from "../../sync";
import { frameFieldOfView, IPHONE_WIDE_CAMERA_FOV, sameFieldOfView } from "./cameraFov";

/**
 * The phone camera's field of view, measured from `camera/frame` intrinsics
 * when frames are flowing and the iPhone wide camera's otherwise.
 *
 * Frames are whole JPEGs, and the protocol cannot unsubscribe, so the
 * dashboard asks for them only while the phone is already publishing them
 * for remote inference. Each frame then costs a
 * selector call and no render: the selection only changes if the intrinsics do.
 */
export function useCameraFov(): { fov: FieldOfView; isDefault: boolean } {
  const isPublishing = useTopicSelector(
    topics.perceptionConfig,
    (config) => config?.backend === InferenceBackend.REMOTE,
  );
  const measured = useTopicSelector(
    topics.cameraFrame,
    (frame) => (frame === undefined ? undefined : frameFieldOfView(frame)),
    { isEqual: sameFieldOfView, isSubscribed: isPublishing },
  );
  return measured === undefined
    ? { fov: IPHONE_WIDE_CAMERA_FOV, isDefault: true }
    : { fov: measured, isDefault: false };
}
