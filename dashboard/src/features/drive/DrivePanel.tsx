import { useState } from "react";
import { EmptyState } from "@astryxdesign/core/EmptyState";
import { HStack } from "@astryxdesign/core/HStack";
import { InfoTip } from "@astryxdesign/core/InfoTip";
import { Text } from "@astryxdesign/core/Text";
import { VStack } from "@astryxdesign/core/VStack";

import { topics, useConnectionState, useTopic } from "../../sync";
import { driveAvailability } from "../../ui/control";
import { usePresence } from "../../ui/presence";
import { Joystick } from "./Joystick";
import { LimitSlider } from "./LimitSlider";
import { stickTwist } from "./stick";
import type { SpeedLimits, Stick } from "./stick";
import { useDriveCommands } from "./useDriveCommands";
import { WheelReadout } from "./WheelReadout";

const DEFAULT_LIMITS: SpeedLimits = { linearMps: 0.2, angularRps: 1.5 };

export function DrivePanel() {
  const connection = useConnectionState();
  const blocked = driveAvailability(useTopic(topics.controlState), usePresence());
  const driveState = useTopic(topics.driveState);
  const [limits, setLimits] = useState(DEFAULT_LIMITS);
  const [stick, setStick] = useState<Stick | null>(null);
  const canDrive = connection === "connected" && blocked === null;

  // Losing the right to drive drops the stick, so regaining it never resumes
  // a drive nobody is holding.
  const [couldDrive, setCouldDrive] = useState(canDrive);
  if (canDrive !== couldDrive) {
    setCouldDrive(canDrive);
    setStick(null);
  }

  useDriveCommands(canDrive && stick !== null ? stickTwist(stick, limits) : null);

  if (connection !== "connected") {
    return (
      <VStack padding={4}>
        <EmptyState
          isCompact
          title="Not connected to the hub"
          description="Driving comes back when the dashboard reconnects. Until then the robot's watchdog keeps the motors stopped."
        />
      </VStack>
    );
  }

  return (
    <VStack padding={4} gap={5}>
      {blocked !== null ? (
        <EmptyState isCompact title={blocked.title} description={blocked.description} />
      ) : (
        <VStack gap={2} align="center">
          <Joystick value={stick} onChange={setStick} isDisabled={false} />
          <HStack gap={1} align="center">
            <Text type="supporting">Hold and drag to drive</Text>
            <InfoTip
              label="Keyboard driving"
              content="Click or tab to the pad, then hold W A S D or the arrow keys. Keys only drive while the pad has focus; letting go or leaving the pad stops the robot."
            />
          </HStack>
        </VStack>
      )}
      <VStack gap={3}>
        <LimitSlider
          label="Top speed"
          value={limits.linearMps}
          onChange={(linearMps) => setLimits({ ...limits, linearMps })}
          min={0.05}
          max={0.6}
          step={0.05}
          format={(value) => `${value.toFixed(2)} m/s`}
        />
        <LimitSlider
          label="Top turn rate"
          value={limits.angularRps}
          onChange={(angularRps) => setLimits({ ...limits, angularRps })}
          min={0.25}
          max={4}
          step={0.25}
          format={(value) => `${value.toFixed(2)} rad/s`}
        />
      </VStack>
      <WheelReadout state={driveState} />
    </VStack>
  );
}
