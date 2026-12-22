import { CalibrationPhase } from "../gen/proto/jbot/v1/calibration_pb";
import type { CalibrationStatus } from "../gen/proto/jbot/v1/calibration_pb";
import { ControlMode } from "../gen/proto/jbot/v1/control_pb";
import type { ControlState } from "../gen/proto/jbot/v1/control_pb";
import type { DriveState } from "../gen/proto/jbot/v1/drive_pb";
import { isSameClient } from "../ui/presence";
import type { PresenceSummary } from "../ui/presence";
import type { StatusTone } from "../ui/StatusLabel";

export function wheelAction({ applied, timedOut }: DriveState) {
  if (timedOut) return "Command timeout";
  if (!applied) return "No wheel data";
  const { left, right } = applied;
  if (!left && !right) return "Idle";
  if (left * right <= 0) return "Turning";
  return left > 0 ? "Forward" : "Reverse";
}

type Action = ReturnType<typeof wheelAction>;

export function isDirection(action: Action | undefined) {
  return action === "Forward" || action === "Reverse" || action === "Turning";
}

export function robotActivity(
  presence: PresenceSummary,
  control: ControlState | undefined,
  calibration: CalibrationStatus | undefined,
  action: Action | undefined,
): { label: string; tone: StatusTone; tooltip?: string } {
  if (!presence.robot) return { label: presence.label, tone: "neutral" };
  if (control?.mode === ControlMode.ESTOPPED) return { label: "Emergency stop", tone: "error" };
  if (control?.mode === ControlMode.AUTONOMOUS || control?.mode === ControlMode.MANUAL) {
    const auto = control.mode === ControlMode.AUTONOMOUS;
    const pilot = control.pilot;
    if (auto && (!pilot || !presence.peers.some((peer) => isSameClient(peer, pilot))))
      return { label: "Pilot offline", tone: "warning" };
    const mode = auto ? "Auto" : "Manual";
    if (action && action !== "Idle") {
      const label = `${mode} · ${action}`;
      if (isDirection(action))
        return {
          label,
          tone: "success",
          tooltip: "Direction reflects motor output. Wheel slip is not measured.",
        };
      return { label, tone: "warning" };
    }
  }
  // Scheduling precedes the exclusive calibration mode. Fitting continues
  // after it releases the motors. Terminal results stay on the Calibrate tab.
  if (calibration?.phase === CalibrationPhase.SCHEDULED)
    return { label: "Calibration scheduled", tone: "accent" };
  if (calibration?.phase === CalibrationPhase.RUNNING)
    return {
      label:
        calibration.progress >= 1
          ? "Fitting calibration"
          : `Calibrating · ${String(Math.round(calibration.progress * 100))}%`,
      tone: "accent",
    };
  switch (control?.mode) {
    case ControlMode.CALIBRATION:
      return { label: "Calibration mode", tone: "neutral" };
    case ControlMode.AUTONOMOUS:
      return { label: action === "Idle" ? "Auto · Idle" : "Pilot control", tone: "neutral" };
    case ControlMode.MANUAL:
      return { label: action === "Idle" ? "Manual · Idle" : "Manual control", tone: "neutral" };
    default:
      return { label: "Waiting for state", tone: "neutral" };
  }
}
