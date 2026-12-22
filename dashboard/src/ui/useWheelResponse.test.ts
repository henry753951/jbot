import { create } from "@bufbuild/protobuf";
import { it, expect } from "vitest";
import { DriveObservationSchema } from "../gen/proto/jbot/v1/calibration_pb";
import { wheelResponse } from "./useWheelResponse";

const sample = create(DriveObservationSchema, {
  windows: 6,
  capturedAtUnixNs: 1000000000n,
  leftTrim: 0.03,
});
it("expires forward trim before diagnostic readings", () => {
  expect(wheelResponse(sample, 1n, 2400)?.trim).toBe(true);
  expect(wheelResponse(sample, 1n, 2500)?.trim).toBe(false);
  expect(wheelResponse(sample, 1n, 31000)).toBeUndefined();
});
it("hides samples when disconnected, reconnected, or unsynced", () => {
  expect(wheelResponse(sample, undefined, 1100)).toBeUndefined();
  expect(wheelResponse(sample, 1000000001n, 1100)).toBeUndefined();
  expect(wheelResponse(sample, 1n, undefined)).toBeUndefined();
  expect(wheelResponse(sample, 1n, 0)).toBeUndefined();
});
it("gives calibration advice priority over temporary trim", () => {
  expect(wheelResponse({ ...sample, checkCalibration: true }, 1n, 1100)?.trim).toBe(false);
});
