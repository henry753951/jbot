import { create } from "@bufbuild/protobuf";
import { describe, expect, it } from "vitest";

import { CameraFrameSchema } from "../../gen/proto/jbot/v1/perception_pb";
import { frameFieldOfView, IPHONE_WIDE_CAMERA_FOV } from "./cameraFov";

const toDegrees = (radians: number) => (radians * 180) / Math.PI;

describe("camera field of view", () => {
  it("defaults to the iPhone wide camera: 68° across a 4:3 image", () => {
    expect(toDegrees(IPHONE_WIDE_CAMERA_FOV.x)).toBeCloseTo(68);
    expect(
      Math.tan(IPHONE_WIDE_CAMERA_FOV.x / 2) / Math.tan(IPHONE_WIDE_CAMERA_FOV.y / 2),
    ).toBeCloseTo(4 / 3);
  });

  it("comes from the pinhole focal lengths and image size", () => {
    const frame = create(CameraFrameSchema, {
      width: 1920,
      height: 1440,
      intrinsics: { fx: 960, fy: 960, cx: 960, cy: 720 },
    });
    const fov = frameFieldOfView(frame);
    expect(fov && toDegrees(fov.x)).toBeCloseTo(90);
    expect(fov && toDegrees(fov.y)).toBeCloseTo(toDegrees(2 * Math.atan(720 / 960)));
  });

  it("keeps the long side on the camera's X when the frame is encoded portrait", () => {
    const landscape = frameFieldOfView(
      create(CameraFrameSchema, { width: 960, height: 720, intrinsics: { fx: 760, fy: 760 } }),
    );
    const portrait = frameFieldOfView(
      create(CameraFrameSchema, { width: 720, height: 960, intrinsics: { fx: 760, fy: 760 } }),
    );
    expect(portrait?.x).toBeCloseTo(landscape?.x ?? NaN);
    expect(portrait?.y).toBeCloseTo(landscape?.y ?? NaN);
  });

  it("is unknown without intrinsics or a size", () => {
    expect(
      frameFieldOfView(create(CameraFrameSchema, { width: 960, height: 720 })),
    ).toBeUndefined();
    expect(
      frameFieldOfView(create(CameraFrameSchema, { intrinsics: { fx: 700, fy: 700 } })),
    ).toBeUndefined();
  });
});
