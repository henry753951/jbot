import type { ReactNode } from "react";
import { create } from "@bufbuild/protobuf";
import { EmptyState } from "@astryxdesign/core/EmptyState";
import { Heading } from "@astryxdesign/core/Heading";
import { HStack } from "@astryxdesign/core/HStack";
import { InfoTip } from "@astryxdesign/core/InfoTip";
import { VStack } from "@astryxdesign/core/VStack";

import type { DriveParams } from "../../gen/proto/jbot/v1/drive_pb";
import { PhoneMountSchema } from "../../gen/proto/jbot/v1/spatial_pb";
import type { PhoneMount } from "../../gen/proto/jbot/v1/spatial_pb";
import { topics, useConnectionState, usePublish, useTopic } from "../../sync";
import { ParamFields } from "./ParamFields";
import type { FieldSpec } from "./ParamFields";

type NumericKey<Message> = {
  [Key in keyof Message]-?: Message[Key] extends number ? Key : never;
}[keyof Message];

type DriveField = FieldSpec<NumericKey<DriveParams>>;

/** Above this the robot can outrun a person reaching for Stop. */
const HIGH_DUTY = 0.7;

const SAFETY_FIELDS: readonly DriveField[] = [
  {
    param: "maxDuty",
    label: "Max duty",
    description: "Caps motor power for every command, calibration included.",
    step: 0.05,
    min: 0,
    max: 1,
    fractionDigits: 2,
    caution: (duty) =>
      duty > HIGH_DUTY ? "High: the robot can move faster than you can stop it" : undefined,
  },
  {
    param: "commandTimeoutMs",
    label: "Command timeout",
    description: "Motors stop when commands stop arriving for this long.",
    units: "ms",
    step: 50,
    min: 50,
    max: 2000,
    fractionDigits: 0,
  },
];

const SPEED_FIELDS: readonly DriveField[] = [
  {
    param: "leftMpsPerDuty",
    label: "Left speed",
    units: "m/s",
    step: 0.01,
    min: 0,
    fractionDigits: 3,
  },
  {
    param: "rightMpsPerDuty",
    label: "Right speed",
    units: "m/s",
    step: 0.01,
    min: 0,
    fractionDigits: 3,
  },
  { param: "leftDeadband", label: "Left deadband", step: 0.01, min: 0, max: 1, fractionDigits: 2 },
  {
    param: "rightDeadband",
    label: "Right deadband",
    step: 0.01,
    min: 0,
    max: 1,
    fractionDigits: 2,
  },
];

const TRACK_FIELDS: readonly DriveField[] = [
  {
    param: "trackWidthM",
    label: "Track width",
    units: "m",
    step: 0.005,
    min: 0.05,
    max: 0.5,
    fractionDigits: 3,
  },
];

const MOUNT_FIELDS: readonly FieldSpec<NumericKey<PhoneMount>>[] = [
  {
    param: "forwardM",
    label: "Forward of centre",
    units: "m",
    step: 0.005,
    min: -0.5,
    max: 0.5,
    fractionDigits: 3,
  },
  {
    param: "leftM",
    label: "Left of centre",
    units: "m",
    step: 0.005,
    min: -0.5,
    max: 0.5,
    fractionDigits: 3,
  },
  {
    param: "yawRad",
    label: "Camera yaw",
    description: "Counter-clockwise from the robot's forward.",
    units: "°",
    step: 1,
    min: -180,
    max: 180,
    fractionDigits: 1,
    scale: 180 / Math.PI,
  },
];

function Group({ title, about, children }: { title: string; about: string; children: ReactNode }) {
  return (
    <VStack as="section" gap={3}>
      <HStack gap={1.5} align="center">
        <Heading level={3}>{title}</Heading>
        <InfoTip label={`About ${title.toLowerCase()}`} content={about} />
      </HStack>
      {children}
    </VStack>
  );
}

export function ParametersPanel() {
  const connection = useConnectionState();
  const params = useTopic(topics.driveParams);
  const publishParams = usePublish(topics.driveParams);
  const mount = useTopic(topics.spatialPhoneMount);
  const publishMount = usePublish(topics.spatialPhoneMount);

  if (connection !== "connected") {
    return (
      <VStack padding={4}>
        <EmptyState
          isCompact
          title="Not connected to the hub"
          description="Parameters can be read and edited once the dashboard reconnects."
        />
      </VStack>
    );
  }

  function commitDrive(param: NumericKey<DriveParams>, value: number) {
    if (params === undefined) return false;
    const next = { ...params };
    next[param] = value;
    return publishParams(next);
  }

  return (
    <VStack padding={4} gap={6}>
      {params === undefined ? (
        <EmptyState
          isCompact
          title="Waiting for the robot's drive parameters"
          description="They appear as soon as the robot publishes them."
        />
      ) : (
        <>
          <Group
            title="Safety"
            about="Limits the robot enforces on every drive command, including calibration. Edits apply when a field loses focus."
          >
            <ParamFields fields={SAFETY_FIELDS} values={params} onCommit={commitDrive} />
          </Group>
          <Group
            title="Drive model"
            about="How wheel duty turns into motion: each wheel's speed at full duty, the duty below which it does not turn, and the distance between the wheels. Calibration fits these; edits apply when a field loses focus."
          >
            <ParamFields fields={SPEED_FIELDS} values={params} onCommit={commitDrive} columns={2} />
            <ParamFields fields={TRACK_FIELDS} values={params} onCommit={commitDrive} />
          </Group>
        </>
      )}
      <Group
        title="Phone mount"
        about="Where the phone sits relative to the robot's centre of rotation, so the room view draws the robot under the phone. Calibration measures it, or enter it here."
      >
        <ParamFields
          fields={MOUNT_FIELDS.slice(0, 2)}
          values={mount}
          onCommit={(param, value) => {
            const next = { ...(mount ?? create(PhoneMountSchema)) };
            next[param] = value;
            return publishMount(next);
          }}
          columns={2}
        />
        <ParamFields
          fields={MOUNT_FIELDS.slice(2)}
          values={mount}
          onCommit={(param, value) => {
            const next = { ...(mount ?? create(PhoneMountSchema)) };
            next[param] = value;
            return publishMount(next);
          }}
        />
      </Group>
    </VStack>
  );
}
