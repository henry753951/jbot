import { useState } from "react";
import { Badge } from "@astryxdesign/core/Badge";
import { Divider } from "@astryxdesign/core/Divider";
import { Heading } from "@astryxdesign/core/Heading";
import { HStack } from "@astryxdesign/core/HStack";
import { Text } from "@astryxdesign/core/Text";
import { VStack } from "@astryxdesign/core/VStack";

import { topics, useTopic } from "../../sync";
import { usePresence } from "../../ui/presence";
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
 * up is forward. Subscribes on its own, so motor reports at command rate
 * render only this. Nothing until the robot reports, and nothing while it is
 * offline: its last report is not what the wheels are doing now.
 */
export function WheelReadout() {
  const state = useTopic(topics.driveState);
  const isRobotOnline = usePresence().robot !== undefined;
  const [previous, setPrevious] = useState(state);
  const [isWatchdogStop, setIsWatchdogStop] = useState(false);
  if (state !== previous) {
    setPrevious(state);
    setIsWatchdogStop(watchdogStoppedMotion(previous, state, isWatchdogStop));
  }
  if (state === undefined || !isRobotOnline) return null;
  return (
    <VStack gap={4}>
      <Divider />
      <Heading level={3}>Wheel duty</Heading>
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
