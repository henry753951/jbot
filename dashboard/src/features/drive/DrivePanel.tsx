import { useRef, useState } from "react";
import { Divider } from "@astryxdesign/core/Divider";
import { EmptyState } from "@astryxdesign/core/EmptyState";
import { Heading } from "@astryxdesign/core/Heading";
import { HStack } from "@astryxdesign/core/HStack";
import { InfoTip } from "@astryxdesign/core/InfoTip";
import { Text } from "@astryxdesign/core/Text";
import { VStack } from "@astryxdesign/core/VStack";

import { topics, useConnectionState, useTopic } from "../../sync";
import { driveAvailability } from "../../ui/control";
import { usePresence } from "../../ui/presence";
import { InactivePad, Joystick } from "./Joystick";
import { LimitSlider } from "./LimitSlider";
import { stickTwist } from "./stick";
import type { SpeedLimits, Stick } from "./stick";
import { useDriveCommands } from "./useDriveCommands";
import { WheelReadout } from "./WheelReadout";

const DEFAULT_LIMITS: SpeedLimits = { linearMps: 0.2, angularRps: 1.5 };

export function DrivePanel() {
  const connection = useConnectionState();
  const presence = usePresence();
  const blocked = driveAvailability(useTopic(topics.controlState), presence);
  const [limits, setLimits] = useState(DEFAULT_LIMITS);
  // The stick moves at pointer rate; only holding it or letting go renders.
  // Losing the right to drive unmounts the pad, which lets go.
  const stick = useRef<Stick | null>(null);
  const [isHeld, setIsHeld] = useState(false);
  const canDrive = connection === "connected" && blocked === null;

  useDriveCommands(
    canDrive && isHeld ? () => stickTwist(stick.current ?? { x: 0, y: 0 }, limits) : null,
  );

  if (connection !== "connected") {
    return (
      <VStack padding={4}>
        <EmptyState
          isCompact
          icon={<InactivePad disconnected />}
          title={connection === "connecting" ? "Connecting to hub" : "Hub disconnected"}
          description="Driving will be available once JetBot connects in Manual mode."
        />
      </VStack>
    );
  }

  return (
    <VStack padding={4} gap={5}>
      {blocked !== null ? (
        <EmptyState
          isCompact
          icon={<InactivePad disconnected={presence.robot === undefined} />}
          title={blocked.title}
          description={blocked.description}
        />
      ) : (
        <VStack gap={2} align="center">
          <Joystick
            onChange={(next) => {
              stick.current = next;
              setIsHeld(next !== null);
            }}
          />
          <HStack gap={1} align="center">
            <Text type="supporting">{isHeld ? "Release to stop" : "Hold and drag to drive"}</Text>
            <InfoTip
              label="Keyboard driving"
              content="Focus the pad and hold WASD or the arrow keys. Release the keys or move focus away to stop."
            />
          </HStack>
        </VStack>
      )}
      <Divider />
      <VStack gap={4}>
        <Heading level={3}>Speed limits</Heading>
        <LimitSlider
          label="Travel speed"
          value={limits.linearMps}
          onChange={(linearMps) => setLimits({ ...limits, linearMps })}
          min={0.05}
          max={0.6}
          step={0.05}
          format={(value) => `${value.toFixed(2)} m/s`}
        />
        <LimitSlider
          label="Turn rate"
          value={limits.angularRps}
          onChange={(angularRps) => setLimits({ ...limits, angularRps })}
          min={0.25}
          max={4}
          step={0.25}
          format={(value) => `${value.toFixed(2)} rad/s`}
        />
      </VStack>
      <WheelReadout />
    </VStack>
  );
}
