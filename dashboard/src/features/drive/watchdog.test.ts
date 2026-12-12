import { create } from "@bufbuild/protobuf";
import { describe, expect, it } from "vitest";

import { DriveStateSchema } from "../../gen/proto/jbot/v1/drive_pb";
import { watchdogStoppedMotion } from "./watchdog";

const moving = create(DriveStateSchema, { applied: { left: 0.3, right: 0.3 } });
const stopped = create(DriveStateSchema, { applied: {} });
const timedOut = create(DriveStateSchema, { applied: {}, timedOut: true });

describe("watchdog stop", () => {
  it("is not reported when the timeout follows the dashboard's closing zero", () => {
    expect(watchdogStoppedMotion(stopped, timedOut, false)).toBe(false);
  });

  it("is reported when commands stopped while the wheels were turning", () => {
    expect(watchdogStoppedMotion(moving, timedOut, false)).toBe(true);
  });

  it("holds until the next command is applied", () => {
    expect(watchdogStoppedMotion(timedOut, timedOut, true)).toBe(true);
    expect(watchdogStoppedMotion(timedOut, moving, true)).toBe(false);
  });
});
