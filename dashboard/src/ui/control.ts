import type { MessageInitShape } from "@bufbuild/protobuf";

import { ControlMode } from "../gen/proto/jbot/v1/control_pb";
import type { ControlState, SetControlModeSchema } from "../gen/proto/jbot/v1/control_pb";
import type { Sender } from "../sync";
import { clientName, isSameClient, roleName } from "./presence";
import type { PresenceSummary } from "./presence";
import type { StatusTone } from "./StatusLabel";

/** Why an action that needs the robot cannot happen now, as a title and one sentence. */
export interface Blocked {
  title: string;
  description: string;
}

const MODES: Record<ControlMode, { label: string; tone: StatusTone }> = {
  [ControlMode.UNSPECIFIED]: { label: "Mode unknown", tone: "neutral" },
  [ControlMode.MANUAL]: { label: "Manual", tone: "success" },
  [ControlMode.AUTONOMOUS]: { label: "Autonomous", tone: "accent" },
  [ControlMode.CALIBRATION]: { label: "Calibrating", tone: "accent" },
  [ControlMode.ESTOPPED]: { label: "E-stopped", tone: "error" },
};

export function modePresentation(state: ControlState | undefined): {
  label: string;
  tone: StatusTone;
} {
  return MODES[state?.mode ?? ControlMode.UNSPECIFIED];
}

export function isEstopped(state: ControlState | undefined): boolean {
  return state?.mode === ControlMode.ESTOPPED;
}

/** "Engaged by dashboard: reason", for the latched e-stop. */
export function estopDescription(state: ControlState): string {
  const by =
    state.estoppedBy === undefined ? "an unknown client" : describeClient(state.estoppedBy);
  if (state.estopReason === "") return `Engaged by ${by}.`;
  const reason = state.estopReason.trim();
  return `Engaged by ${by}: ${reason}${/[.!?]$/.test(reason) ? "" : "."}`;
}

function describeClient(sender: Sender): string {
  const name = clientName(sender);
  const role = roleName(sender.role).toLowerCase();
  return name === role ? name : `${name} (${role})`;
}

function robotOffline(action: string): Blocked {
  return {
    title: "Robot offline",
    description: `The robot agent is not connected to the hub, so ${action}.`,
  };
}

/**
 * Whether the dashboard's drive commands reach the motors, and why not when
 * they do not. The robot drops them in every mode but Manual, so the pad is
 * only offered then.
 */
export function driveAvailability(
  state: ControlState | undefined,
  presence: PresenceSummary,
): Blocked | null {
  if (presence.robot === undefined) return robotOffline("nothing would drive");
  switch (state?.mode) {
    case ControlMode.MANUAL:
      return null;
    case ControlMode.ESTOPPED:
      return {
        title: "E-stop engaged",
        description: `${estopDescription(state)} Release it in the top bar to drive.`,
      };
    case ControlMode.CALIBRATION:
      return {
        title: "Calibration is driving",
        description: "Cancel it on the Calibrate tab, or stop the robot, to take over.",
      };
    case ControlMode.AUTONOMOUS: {
      const pilot = state.pilot;
      const name = pilot === undefined ? "the pilot" : clientName(pilot);
      const isPilotOnline =
        pilot !== undefined && presence.peers.some((peer) => isSameClient(peer, pilot));
      return isPilotOnline
        ? {
            title: `Pilot ${name} is driving`,
            description: "Autonomous mode. Switch to Manual in the top bar to drive from here.",
          }
        : {
            title: `Pilot ${name} is offline`,
            description: "Autonomous mode, so nothing drives. Switch to Manual in the top bar.",
          };
    }
    default:
      return { title: "Waiting for the robot", description: "Its control mode is not known yet." };
  }
}

/** Why a calibration cannot be started now; the robot refuses it in these cases. */
export function calibrationAvailability(
  state: ControlState | undefined,
  presence: PresenceSummary,
): Blocked | null {
  if (presence.robot === undefined) return robotOffline("it cannot calibrate");
  if (state !== undefined && isEstopped(state)) {
    return {
      title: "E-stop engaged",
      description: `${estopDescription(state)} Release it in the top bar to calibrate.`,
    };
  }
  return null;
}

export interface ModeChoice {
  /** Stable key for the choice: "manual" or one per pilot. */
  value: string;
  label: string;
  description: string;
  request: MessageInitShape<typeof SetControlModeSchema>;
  /** When set, the choice cannot be made and this says why. */
  disabledReason?: string;
}

export interface ModeChoices {
  /** The choice matching the robot's current mode, if it is one of them. */
  selected: string | undefined;
  choices: ModeChoice[];
  /** When set, no mode can be chosen now and this says why. */
  lockedReason?: string;
}

function pilotValue(pilot: Pick<Sender, "role" | "name">): string {
  return `autonomous:${String(pilot.role)}:${pilot.name}`;
}

/**
 * What the mode switch offers: Manual, and Autonomous with each online
 * service as pilot. Calibrating and e-stopped are states the robot enters on
 * its own, so they lock the switch instead of being choices.
 */
export function modeChoices(
  state: ControlState | undefined,
  presence: PresenceSummary,
): ModeChoices {
  const manual: ModeChoice = {
    value: "manual",
    label: "Manual",
    description: "The dashboard and the phone drive",
    request: { mode: ControlMode.MANUAL },
  };
  const pilots: Pick<Sender, "role" | "name">[] = [...presence.services];
  const current = state?.mode === ControlMode.AUTONOMOUS ? state.pilot : undefined;
  if (current !== undefined && !pilots.some((pilot) => isSameClient(pilot, current))) {
    pilots.push(current);
  }
  const autonomous: ModeChoice[] = pilots.map((pilot) => {
    const isOnline = presence.peers.some((peer) => isSameClient(peer, pilot));
    return {
      value: pilotValue(pilot),
      label: `Autonomous: ${clientName(pilot)}`,
      description: `Only ${clientName(pilot)} drives`,
      request: {
        mode: ControlMode.AUTONOMOUS,
        pilot: { role: pilot.role, name: pilot.name },
      },
      ...(isOnline ? {} : { disabledReason: "Offline" }),
    };
  });
  if (autonomous.length === 0) {
    autonomous.push({
      value: "autonomous",
      label: "Autonomous",
      description: "Needs a pilot: no service is online",
      request: { mode: ControlMode.AUTONOMOUS },
      disabledReason: "No service is online to pilot the robot",
    });
  }

  const selected =
    state?.mode === ControlMode.MANUAL
      ? manual.value
      : current === undefined
        ? undefined
        : pilotValue(current);
  const choices = [manual, ...autonomous];
  const lockedReason = lockReason(state, presence);
  return lockedReason === undefined ? { selected, choices } : { selected, choices, lockedReason };
}

function lockReason(state: ControlState | undefined, presence: PresenceSummary) {
  if (presence.robot === undefined) return "The robot is offline.";
  if (state?.mode === ControlMode.ESTOPPED) return "Release the e-stop to change mode.";
  if (state?.mode === ControlMode.CALIBRATION) {
    return "Calibration is running. The robot returns to Manual when it ends.";
  }
  if (state === undefined) return "Waiting for the robot's control mode.";
  return undefined;
}
