import { useEffect, useEffectEvent } from "react";

import type { Twist } from "../../gen/proto/jbot/v1/drive_pb";
import { topics, usePublish } from "../../sync";

// Well inside the robot's command timeout (500 ms by default), so one late
// frame on Wi-Fi does not trip the watchdog mid-drive.
const COMMAND_PERIOD_MS = 50;

/**
 * While `currentTwist` is set, publishes what it returns on drive/command at
 * a steady rate, so a changing stick costs no render; a zero twist goes out
 * as soon as it is cleared or the caller unmounts. The robot's watchdog is
 * the backstop for a lost connection, not the way to stop.
 */
export function useDriveCommands(
  currentTwist: (() => Pick<Twist, "linearMps" | "angularRps">) | null,
) {
  const publish = usePublish(topics.driveCommand);
  const isDriving = currentTwist !== null;

  const sendCurrent = useEffectEvent(() => {
    if (currentTwist !== null) publish({ target: { case: "twist", value: currentTwist() } });
  });

  useEffect(() => {
    if (!isDriving) return;
    sendCurrent();
    const timer = setInterval(() => sendCurrent(), COMMAND_PERIOD_MS);
    return () => {
      clearInterval(timer);
      publish({ target: { case: "twist", value: {} } });
    };
  }, [isDriving, publish]);
}
