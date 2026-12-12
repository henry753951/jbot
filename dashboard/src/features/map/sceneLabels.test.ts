import { Euler, Quaternion, Vector3 } from "three";
import { describe, expect, it } from "vitest";

import { SurfaceKind } from "../../gen/proto/jbot/v1/spatial_pb";
import {
  cameraLabel,
  cameraPoseLabel,
  formatMetres,
  objectLabel,
  surfaceLabel,
} from "./sceneLabels";

describe("scene tooltips", () => {
  it("prints metres to two decimals without trailing zeros", () => {
    expect(formatMetres(1.2)).toBe("1.2");
    expect(formatMetres(0.75)).toBe("0.75");
    expect(formatMetres(2)).toBe("2");
    expect(formatMetres(0.8999)).toBe("0.9");
  });

  it("names objects by category with width × depth × height", () => {
    expect(objectLabel("table", { x: 1.2, y: 0.75, z: 0.8 })).toBe("Table · 1.2 × 0.8 × 0.75 m");
    expect(objectLabel("washer_dryer", { x: 0.6, y: 0.85, z: 0.6 })).toBe(
      "Washer dryer · 0.6 × 0.6 × 0.85 m",
    );
    expect(objectLabel("", { x: 1, y: 1, z: 1 })).toBe("Object · 1 × 1 × 1 m");
  });

  it("names walls and openings by width", () => {
    expect(surfaceLabel(SurfaceKind.DOOR, 0.9)).toBe("Door · 0.9 m");
    expect(surfaceLabel(SurfaceKind.UNSPECIFIED, 4)).toBe("Wall · 4 m");
  });

  it("says when the camera's field of view is the default rather than measured", () => {
    expect(cameraLabel((68 * Math.PI) / 180, true)).toBe("Phone camera · FOV 68° (default)");
    expect(cameraLabel((64.6 * Math.PI) / 180, false)).toBe("Phone camera · FOV 65°");
  });

  it("reads yaw, pitch and roll in ARKit's YXZ order", () => {
    const quaternion = new Quaternion().setFromEuler(
      new Euler((-20 * Math.PI) / 180, (30 * Math.PI) / 180, (10 * Math.PI) / 180, "YXZ"),
    );
    expect(cameraPoseLabel(new Vector3(1.234, 0.2, -0.5), quaternion)).toBe(
      "x 1.23, y 0.20, z -0.50 m · yaw 30°, pitch -20°, roll 10°",
    );
  });
});
