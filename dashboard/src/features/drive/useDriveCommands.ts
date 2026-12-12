import { useEffect, useEffectEvent } from "react";

import type { Twist } from "../../gen/proto/jbot/v1/drive_pb";
import { topics, usePublish } from "../../sync";

// Well inside the robot's command timeout (500 ms by default), so one late
// frame on Wi-Fi does not trip the watchdog mid-drive.
const COMMAND_PERIOD_MS = 50;

/**
 * Publishes `twist` on drive/command at a steady rate while it is set, and a
 * zero twist as soon as it is cleared or the caller unmounts. The robot's
 * watchdog is the backstop for a lost connection, not the way to stop.
 */
export function useDriveCommands(twist: Pick<Twist, "linearMps" | "angularRps"> | null) {
  const publish = usePublish(topics.driveCommand);
  const isDriving = twist !== null;

  const sendCurrent = useEffectEvent(() => {
    if (twist !== null) publish({ target: { case: "twist", value: twist } });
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
