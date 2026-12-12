import { useState } from "react";
import { Badge } from "@astryxdesign/core/Badge";
import { HStack } from "@astryxdesign/core/HStack";
import { Text } from "@astryxdesign/core/Text";
import { VStack } from "@astryxdesign/core/VStack";

import type { DriveState } from "../../gen/proto/jbot/v1/drive_pb";
import { watchdogStoppedMotion } from "./watchdog";
import styles from "./WheelReadout.module.css";

function WheelBar({ side, duty }: { side: string; duty: number }) {
  const percent = Math.round(duty * 100);
  const reach = `${String(Math.min(50, Math.abs(duty) * 50))}%`;
  return (
    <VStack gap={1} align="center" className={styles.wheel}>
      <div
        className={styles.track}
        role="meter"
        aria-label={`${side} wheel duty`}
        aria-valuemin={-100}
        aria-valuemax={100}
        aria-valuenow={percent}
        aria-valuetext={`${String(percent)}%`}
      >
        <div
          className={styles.fill}
          style={duty >= 0 ? { bottom: "50%", height: reach } : { top: "50%", height: reach }}
        />
      </div>
      <Text type="supporting" hasTabularNumbers>
        {`${String(percent)}%`}
      </Text>
      <Text type="supporting">{side}</Text>
    </VStack>
  );
}

/**
 * What the motors are being driven at, as one bar per wheel centred on zero:
 * up is forward. A quiet line until the robot reports anything.
 */
export function WheelReadout({ state }: { state: DriveState | undefined }) {
  const [previous, setPrevious] = useState(state);
  const [isWatchdogStop, setIsWatchdogStop] = useState(false);
  if (state !== previous) {
    setPrevious(state);
    setIsWatchdogStop(watchdogStoppedMotion(previous, state, isWatchdogStop));
  }
  if (state === undefined) {
    return <Text type="supporting">No motor report from the robot yet.</Text>;
  }
  return (
    <VStack gap={2} align="center">
      <HStack gap={6} justify="center">
        <WheelBar side="Left" duty={state.applied?.left ?? 0} />
        <WheelBar side="Right" duty={state.applied?.right ?? 0} />
      </HStack>
      {isWatchdogStop && (
        <Badge variant="warning" label="Watchdog stopped the motors: commands stopped arriving" />
      )}
    </VStack>
  );
}
