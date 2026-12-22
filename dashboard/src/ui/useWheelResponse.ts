import { useEffect, useState } from "react";
import type { DriveObservation } from "../gen/proto/jbot/v1/calibration_pb";
import { topics, unixNsToMs, useHubClock, useTopic } from "../sync";
import { usePresence } from "./presence";

export function wheelResponse(
  sample: DriveObservation | undefined,
  connectedAt: bigint | undefined,
  now: number | undefined,
) {
  if (
    !sample?.windows ||
    !connectedAt ||
    now === undefined ||
    sample.capturedAtUnixNs < connectedAt
  )
    return;
  const age = now - unixNsToMs(sample.capturedAtUnixNs);
  if (age < -150 || age >= 30000) return;
  const trim =
    !sample.checkCalibration && age < 1500 && (sample.leftTrim > 0 || sample.rightTrim > 0);
  return { sample, trim, expiresIn: (trim ? 1500 : 30000) - age };
}

export function useWheelResponse() {
  const sample = useTopic(topics.calibrationObservation);
  const { robot, phone } = usePresence();
  const clock = useHubClock();
  const [, tick] = useState(0);
  const response = wheelResponse(
    sample,
    robot && phone
      ? robot.connectedAtUnixNs > phone.connectedAtUnixNs
        ? robot.connectedAtUnixNs
        : phone.connectedAtUnixNs
      : undefined,
    clock?.now(),
  );
  const remaining = response?.expiresIn;
  useEffect(() => {
    if (remaining === undefined) return;
    const id = window.setTimeout(() => tick((n) => n + 1), Math.ceil(remaining));
    return () => window.clearTimeout(id);
  }, [remaining]);
  return response;
}
