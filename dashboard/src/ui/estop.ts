import type { MessageInitShape } from "@bufbuild/protobuf";

import type { SetEstopSchema } from "../gen/proto/jbot/v1/control_pb";
import type { DriveCommandSchema } from "../gen/proto/jbot/v1/drive_pb";

export const STOP_REASON = "Stop robot pressed on the dashboard";
export const RELEASE_REASON = "Released from the dashboard";

/** The two ways the dashboard stops the robot, as `usePublish` and `useCall` return them. */
export interface StopChannels {
  publishDrive: (command: MessageInitShape<typeof DriveCommandSchema>) => boolean;
  callEstop: (request: MessageInitShape<typeof SetEstopSchema>) => Promise<void>;
}

/**
 * Zeroes the drive at once, then latches the robot's e-stop. The zero twist
 * goes out first and whatever the call does, so the robot stops even when the
 * e-stop is refused or the robot agent is not there to answer. Rejects with
 * the call's error when the e-stop was not confirmed.
 */
export async function engageEstop({ publishDrive, callEstop }: StopChannels): Promise<void> {
  publishDrive({ target: { case: "twist", value: {} } });
  await callEstop({ engaged: true, reason: STOP_REASON });
}

export async function releaseEstop({ callEstop }: Pick<StopChannels, "callEstop">): Promise<void> {
  await callEstop({ engaged: false, reason: RELEASE_REASON });
}

export const STOP_SHORTCUT = "Escape";

/**
 * Whether a keydown is the stop shortcut. Escape still reaches fields and
 * dialogs first: typing in a field, or a key some control already handled
 * (closing a popover), never stops the robot.
 */
export function isStopShortcut(event: KeyboardEvent): boolean {
  if (event.key !== STOP_SHORTCUT || event.repeat || event.defaultPrevented) return false;
  const target = event.target;
  if (!(target instanceof HTMLElement)) return true;
  return !(
    target.isContentEditable ||
    target instanceof HTMLInputElement ||
    target instanceof HTMLTextAreaElement ||
    target instanceof HTMLSelectElement
  );
}
