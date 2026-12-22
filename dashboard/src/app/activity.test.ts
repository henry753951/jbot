import { create } from "@bufbuild/protobuf";
import { describe, expect, it } from "vitest";
import { CalibrationPhase, CalibrationStatusSchema } from "../gen/proto/jbot/v1/calibration_pb";
import { ControlMode, ControlStateSchema } from "../gen/proto/jbot/v1/control_pb";
import { DriveStateSchema } from "../gen/proto/jbot/v1/drive_pb";
import { PresenceSchema } from "../gen/proto/jbot/v1/hub_pb";
import { Role } from "../sync";
import { summarisePresence } from "../ui/presence";
import { robotActivity, wheelAction } from "./activity";

const online = summarisePresence(
  "connected",
  create(PresenceSchema, { peers: [{ role: Role.ROBOT }] }),
);
const manual = create(ControlStateSchema, { mode: ControlMode.MANUAL });
const scheduled = create(CalibrationStatusSchema, { phase: CalibrationPhase.SCHEDULED });

describe("robot activity", () => {
  it("never presents retained activity as live after a disconnect or e-stop", () => {
    const offline = summarisePresence("connected", create(PresenceSchema));
    const stopped = create(ControlStateSchema, { mode: ControlMode.ESTOPPED });
    expect(robotActivity(offline, manual, scheduled, "Forward").label).toBe("Robot offline");
    expect(robotActivity(online, stopped, scheduled, "Forward")).toEqual({
      label: "Emergency stop",
      tone: "error",
    });
  });
  it("reports scheduling and fitting outside exclusive calibration mode", () => {
    expect(robotActivity(online, manual, scheduled, "Idle").label).toBe("Calibration scheduled");
    const fitting = create(CalibrationStatusSchema, {
      phase: CalibrationPhase.RUNNING,
      progress: 1,
    });
    expect(robotActivity(online, manual, fitting, undefined).label).toBe("Fitting calibration");
    const done = create(CalibrationStatusSchema, { phase: CalibrationPhase.SUCCEEDED });
    expect(robotActivity(online, manual, done, "Idle").label).toBe("Manual · Idle");
  });
  it("reports calibration progress even while the recorder drives the motors", () => {
    const calibrating = create(ControlStateSchema, { mode: ControlMode.CALIBRATION });
    const run = create(CalibrationStatusSchema, {
      phase: CalibrationPhase.RUNNING,
      progress: 0.42,
    });
    expect(robotActivity(online, calibrating, run, "Turning").label).toBe("Calibrating · 42%");
  });
  it("prioritizes active output over a pending calibration and marks lost data", () => {
    const active = robotActivity(online, manual, scheduled, "Forward");
    expect(active.label).toBe("Manual · Forward");
    expect(active.tooltip).toContain("motor output");
    expect(robotActivity(online, manual, undefined, "No wheel data")).toEqual({
      label: "Manual · No wheel data",
      tone: "warning",
    });
  });
  it("distinguishes an unavailable pilot from a running one", () => {
    const auto = create(ControlStateSchema, {
      mode: ControlMode.AUTONOMOUS,
      pilot: { role: Role.PHONE },
    });
    expect(robotActivity(online, auto, undefined, "Forward").label).toBe("Pilot offline");
    const pilot = summarisePresence(
      "connected",
      create(PresenceSchema, { peers: [{ role: Role.ROBOT }, { role: Role.PHONE }] }),
    );
    expect(robotActivity(pilot, auto, undefined, "Forward").label).toBe("Auto · Forward");
  });
  it.each([
    [0, 0, "Idle"],
    [1, 0, "Turning"],
    [-1, 1, "Turning"],
    [0.2, 0.4, "Forward"],
    [-0.2, -0.4, "Reverse"],
  ] as const)("applied duties %s, %s show %s", (left, right, direction) => {
    expect(wheelAction(create(DriveStateSchema, { applied: { left, right } }))).toBe(direction);
  });
  it("distinguishes timeouts and missing samples from idle", () => {
    expect(wheelAction(create(DriveStateSchema, { timedOut: true, applied: {} }))).toBe(
      "Command timeout",
    );
    expect(wheelAction(create(DriveStateSchema))).toBe("No wheel data");
  });
});
