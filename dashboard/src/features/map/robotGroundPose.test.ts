import { create } from "@bufbuild/protobuf";
import { Euler, Quaternion, Vector3 } from "three";
import { describe, expect, it } from "vitest";

import { QuaternionSchema, Vector3Schema } from "../../gen/proto/jbot/v1/common_pb";
import { PhoneMountSchema } from "../../gen/proto/jbot/v1/spatial_pb";
import { robotGroundPose, sameDisplayPose } from "./robotGroundPose";

function phoneAt(x: number, z: number, yaw: number) {
  const { x: qx, y: qy, z: qz, w } = new Quaternion().setFromEuler(new Euler(-0.3, yaw, 0, "YXZ"));
  return {
    position: create(Vector3Schema, { x, y: 0.2, z }),
    orientation: create(QuaternionSchema, { x: qx, y: qy, z: qz, w }),
  };
}

describe("robotGroundPose", () => {
  it("is the phone's ground pose without a mount", () => {
    const pose = robotGroundPose(phoneAt(1, 2, 0.5), undefined);

    expect(pose.x).toBeCloseTo(1);
    expect(pose.z).toBeCloseTo(2);
    expect(pose.heading).toBeCloseTo(0.5);
  });

  it("puts the centre behind a phone mounted ahead of it", () => {
    const mount = create(PhoneMountSchema, { forwardM: 0.1 });

    const facingMinusZ = robotGroundPose(phoneAt(0, 0, 0), mount);
    expect(facingMinusZ.x).toBeCloseTo(0);
    expect(facingMinusZ.z).toBeCloseTo(0.1);

    const facingMinusX = robotGroundPose(phoneAt(0, 0, Math.PI / 2), mount);
    expect(facingMinusX.x).toBeCloseTo(0.1);
    expect(facingMinusX.z).toBeCloseTo(0);
  });

  it("puts the centre to the right of a phone mounted on the left", () => {
    const pose = robotGroundPose(phoneAt(0, 0, 0), create(PhoneMountSchema, { leftM: 0.05 }));

    expect(pose.x).toBeCloseTo(0.05);
    expect(pose.z).toBeCloseTo(0);
  });

  it("turns the heading back by the phone's yaw on the robot", () => {
    const mount = create(PhoneMountSchema, { forwardM: 0.1, yawRad: Math.PI / 2 });

    // The camera looks along -X, so the robot faces -Z with the phone 10 cm ahead.
    const pose = robotGroundPose(phoneAt(0, -0.1, Math.PI / 2), mount);

    expect(pose.heading).toBeCloseTo(0);
    expect(pose.x).toBeCloseTo(0);
    expect(pose.z).toBeCloseTo(0);
  });
});

it("filters pose jitter but accepts accumulated translation, yaw and height changes", () => {
  const last = {
    position: new Vector3(0, 0.2, 0),
    quaternion: new Quaternion().setFromEuler(new Euler(-0.3, 0, 0, "YXZ")),
  };
  expect(sameDisplayPose(last, phoneAt(0.001, 0, 0.002))).toBe(true);
  expect(sameDisplayPose(last, phoneAt(0.007, 0, 0))).toBe(false);
  expect(sameDisplayPose(last, phoneAt(0, 0, 0.02))).toBe(false);
  const lifted = phoneAt(0, 0, 0);
  lifted.position.y += 0.01;
  expect(sameDisplayPose(last, lifted)).toBe(false);
});
