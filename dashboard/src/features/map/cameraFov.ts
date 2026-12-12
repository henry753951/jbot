import type { CameraFrame } from "../../gen/proto/jbot/v1/perception_pb";
import type { FieldOfView } from "../../scene/frustum";

/**
 * The iPhone wide camera as ARKit delivers it: a 4:3 image about 68° across
 * its long side. Stands in until a camera frame carries real intrinsics.
 */
export const IPHONE_WIDE_CAMERA_FOV: FieldOfView = fieldOfView(68, 4 / 3);

function fieldOfView(longSideDegrees: number, aspect: number): FieldOfView {
  const x = (longSideDegrees * Math.PI) / 180;
  return { x, y: 2 * Math.atan(Math.tan(x / 2) / aspect) };
}

/**
 * Field of view from a frame's pinhole intrinsics, or undefined when the frame
 * has none. Frames are encoded upright, so the image's long side, whichever of
 * width and height that is, is the sensor's long side and the camera's local X.
 */
export function frameFieldOfView(
  frame: Pick<CameraFrame, "width" | "height" | "intrinsics">,
): FieldOfView | undefined {
  const { width, height, intrinsics } = frame;
  if (intrinsics === undefined || !(intrinsics.fx > 0 && intrinsics.fy > 0)) return undefined;
  if (!(width > 0 && height > 0)) return undefined;
  const across = 2 * Math.atan(width / (2 * intrinsics.fx));
  const down = 2 * Math.atan(height / (2 * intrinsics.fy));
  return width >= height ? { x: across, y: down } : { x: down, y: across };
}

export function sameFieldOfView(a: FieldOfView | undefined, b: FieldOfView | undefined): boolean {
  if (a === undefined || b === undefined) return a === b;
  return Math.abs(a.x - b.x) < 1e-4 && Math.abs(a.y - b.y) < 1e-4;
}
