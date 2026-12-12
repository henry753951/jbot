import { create } from "@bufbuild/protobuf";
import { describe, expect, it } from "vitest";

import { ControlMode, ControlStateSchema } from "../gen/proto/jbot/v1/control_pb";
import type { ControlState } from "../gen/proto/jbot/v1/control_pb";
import { PresenceSchema } from "../gen/proto/jbot/v1/hub_pb";
import { Role } from "../sync";
import { calibrationAvailability, driveAvailability, modeChoices } from "./control";
import { summarisePresence } from "./presence";

const ROBOT: [Role, string] = [Role.ROBOT, "jetbot"];
const INFERENCE: [Role, string] = [Role.SERVICE, "inference"];

function online(...peers: [Role, string][]) {
  return summarisePresence(
    "connected",
    create(PresenceSchema, { peers: peers.map(([role, name]) => ({ role, name })) }),
  );
}

const MANUAL = create(ControlStateSchema, { mode: ControlMode.MANUAL });
const CALIBRATING = create(ControlStateSchema, { mode: ControlMode.CALIBRATION });
const ESTOPPED = create(ControlStateSchema, {
  mode: ControlMode.ESTOPPED,
  estoppedBy: { role: Role.PHONE, name: "iPhone" },
  estopReason: "bumped a chair",
});

function autonomous(pilot: [Role, string]): ControlState {
  return create(ControlStateSchema, {
    mode: ControlMode.AUTONOMOUS,
    pilot: { role: pilot[0], name: pilot[1] },
  });
}

describe("driveAvailability", () => {
  it("lets the dashboard drive only in Manual with the robot online", () => {
    expect(driveAvailability(MANUAL, online(ROBOT))).toBeNull();
    expect(driveAvailability(MANUAL, online())?.title).toBe("Robot offline");
  });

  it("says who holds the robot in every other mode", () => {
    expect(driveAvailability(autonomous(INFERENCE), online(ROBOT, INFERENCE))?.title).toBe(
      "Pilot inference is driving",
    );
    expect(driveAvailability(autonomous(INFERENCE), online(ROBOT))?.title).toBe(
      "Pilot inference is offline",
    );
    expect(driveAvailability(CALIBRATING, online(ROBOT))?.title).toBe("Calibration is driving");

    const estop = driveAvailability(ESTOPPED, online(ROBOT));
    expect(estop?.title).toBe("E-stop engaged");
    expect(estop?.description).toContain("iPhone (phone): bumped a chair");
  });

  it("waits for the robot's mode rather than guessing it", () => {
    expect(driveAvailability(undefined, online(ROBOT))?.title).toBe("Waiting for the robot");
  });
});

describe("calibrationAvailability", () => {
  it("blocks a start while the robot is offline or e-stopped, and only then", () => {
    expect(calibrationAvailability(MANUAL, online())?.title).toBe("Robot offline");
    expect(calibrationAvailability(ESTOPPED, online(ROBOT))?.title).toBe("E-stop engaged");
    expect(calibrationAvailability(MANUAL, online(ROBOT))).toBeNull();
    expect(calibrationAvailability(autonomous(INFERENCE), online(ROBOT, INFERENCE))).toBeNull();
  });
});

describe("modeChoices", () => {
  it("offers Autonomous with each online service as pilot", () => {
    const { selected, choices, lockedReason } = modeChoices(
      MANUAL,
      online(ROBOT, INFERENCE, [Role.SERVICE, "planner"], [Role.PHONE, "iPhone"]),
    );

    expect(lockedReason).toBeUndefined();
    expect(selected).toBe("manual");
    expect(choices.map((choice) => choice.label)).toEqual([
      "Manual",
      "Autonomous: inference",
      "Autonomous: planner",
    ]);
    expect(choices[1]?.request).toEqual({
      mode: ControlMode.AUTONOMOUS,
      pilot: { role: Role.SERVICE, name: "inference" },
    });
    expect(choices.every((choice) => choice.disabledReason === undefined)).toBe(true);
  });

  it("disables Autonomous with the reason when no service is online", () => {
    const autonomousChoice = modeChoices(MANUAL, online(ROBOT)).choices[1];

    expect(autonomousChoice?.disabledReason).toBe("No service is online to pilot the robot");
  });

  it("keeps the current pilot selected and marked offline when it leaves", () => {
    const { selected, choices } = modeChoices(autonomous(INFERENCE), online(ROBOT));

    expect(choices.find((choice) => choice.value === selected)).toMatchObject({
      label: "Autonomous: inference",
      disabledReason: "Offline",
    });
  });

  it("locks the switch in the modes the robot enters on its own", () => {
    expect(modeChoices(ESTOPPED, online(ROBOT, INFERENCE))).toMatchObject({
      selected: undefined,
      lockedReason: "Release the e-stop to change mode.",
    });
    expect(modeChoices(CALIBRATING, online(ROBOT)).lockedReason).toMatch(/^Calibration is running/);
    expect(modeChoices(MANUAL, online()).lockedReason).toBe("The robot is offline.");
  });
});
