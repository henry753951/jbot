import { create } from "@bufbuild/protobuf";
import { PerspectiveCamera, Vector3 } from "three";
import { describe, expect, it } from "vitest";

import { RoomMapSchema } from "../../gen/proto/jbot/v1/spatial_pb";
import { DEFAULT_FRAMING, placeCamera, roomFraming } from "./framing";

describe("room camera", () => {
  it("frames rotated furniture and ignores missing sizes in a partial scan", () => {
    const map = create(RoomMapSchema, {
      objects: [
        {
          size: { x: 4, y: 2, z: 1 },
          pose: {
            position: { x: 8, y: 1, z: -3 },
            orientation: { y: Math.SQRT1_2, w: Math.SQRT1_2 },
          },
        },
      ],
      surfaces: [{}],
    });
    const bounds = roomFraming(map);
    expect(bounds.min.x).toBeCloseTo(7.5);
    expect(bounds.max.z).toBeCloseTo(-1);
    expect(roomFraming(create(RoomMapSchema))).toEqual(DEFAULT_FRAMING);
  });

  it.each(["orbit", "top"] as const)("keeps all corners in frame in %s view", (view) => {
    const bounds = DEFAULT_FRAMING.clone().set(new Vector3(-11, -1, 5), new Vector3(2, 2, 8));
    for (const aspect of [0.55, 1, 2.2]) {
      const { direction, target, distance, fov } = placeCamera(bounds, view, aspect);
      const camera = new PerspectiveCamera(fov, aspect, 0.02, 1000);
      camera.position.copy(target).addScaledVector(direction, distance);
      camera.lookAt(target);
      camera.updateMatrixWorld();
      expect(camera.position.y).toBeGreaterThan(bounds.max.y);
      for (const x of [-11, 2])
        for (const y of [-1, 2])
          for (const z of [5, 8]) {
            const point = new Vector3(x, y, z).project(camera);
            expect(Math.max(Math.abs(point.x), Math.abs(point.y))).toBeLessThan(0.94);
            expect(Math.abs(point.z)).toBeLessThan(1);
          }
    }
  });
});
