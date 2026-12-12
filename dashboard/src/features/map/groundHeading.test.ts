import { create } from "@bufbuild/protobuf";
import { Euler, Quaternion } from "three";
import { describe, expect, it } from "vitest";

import { QuaternionSchema } from "../../gen/proto/jbot/v1/common_pb";
import { groundHeading } from "./groundHeading";

function orientation(pitch: number, yaw: number, roll: number) {
  const { x, y, z, w } = new Quaternion().setFromEuler(new Euler(pitch, yaw, roll, "YXZ"));
  return create(QuaternionSchema, { x, y, z, w });
}

describe("groundHeading", () => {
  it("is zero when the camera looks along -Z", () => {
    expect(groundHeading(orientation(0, 0, 0))).toBeCloseTo(0);
  });

  it("follows yaw and ignores pitch and roll", () => {
    expect(groundHeading(orientation(0, Math.PI / 2, 0))).toBeCloseTo(Math.PI / 2);
    expect(groundHeading(orientation(-0.4, -1, 0.3))).toBeCloseTo(-1);
  });
});
