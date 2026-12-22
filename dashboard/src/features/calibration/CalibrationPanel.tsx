import { useState, useTransition } from "react";
import { AlertDialog } from "@astryxdesign/core/AlertDialog";
import { Banner } from "@astryxdesign/core/Banner";
import { Button } from "@astryxdesign/core/Button";
import { EmptyState } from "@astryxdesign/core/EmptyState";
import { HStack } from "@astryxdesign/core/HStack";
import { InfoTip } from "@astryxdesign/core/InfoTip";
import { ProgressBar } from "@astryxdesign/core/ProgressBar";
import { SegmentedControl, SegmentedControlItem } from "@astryxdesign/core/SegmentedControl";
import { Text } from "@astryxdesign/core/Text";
import { VStack } from "@astryxdesign/core/VStack";

import { CalibrationPhase } from "../../gen/proto/jbot/v1/calibration_pb";
import type { CalibrationStatus } from "../../gen/proto/jbot/v1/calibration_pb";
import { TrackingState } from "../../gen/proto/jbot/v1/spatial_pb";
import {
  topics,
  unixMsToNs,
  usePublish,
  useCall,
  useConnectionState,
  useHubClock,
  useTopic,
  useTopicSelector,
} from "../../sync";
import { calibrationAvailability } from "../../ui/control";
import { NumericField } from "../../ui/NumericField";
import { usePresence } from "../../ui/presence";
import { StatusLabel } from "../../ui/StatusLabel";
import type { StatusTone } from "../../ui/StatusLabel";
import { Countdown } from "./Countdown";
import { Switch } from "@astryxdesign/core/Switch";
import { useWheelResponse } from "../../ui/useWheelResponse";
import { FittedResults } from "./FittedResults";

const PHASES: Record<CalibrationPhase, { label: string; tone: StatusTone }> = {
  [CalibrationPhase.UNSPECIFIED]: { label: "Not calibrated", tone: "neutral" },
  [CalibrationPhase.IDLE]: { label: "Ready", tone: "neutral" },
  [CalibrationPhase.SCHEDULED]: { label: "Scheduled", tone: "accent" },
  [CalibrationPhase.RUNNING]: { label: "Running", tone: "accent" },
  [CalibrationPhase.SUCCEEDED]: { label: "Calibrated", tone: "success" },
  [CalibrationPhase.FAILED]: { label: "Failed", tone: "error" },
};

const START_DELAYS = [
  { value: "now", label: "Now", seconds: 0 },
  { value: "30", label: "In 30 s", seconds: 30 },
  { value: "60", label: "In 1 min", seconds: 60 },
  { value: "custom", label: "Custom", seconds: undefined },
] as const;

type StartDelay = (typeof START_DELAYS)[number]["value"];

const ABOUT =
  "Drives short straight runs and spins in place while the phone watches, then fits the drive model and finds where the phone sits on the robot. Takes about a minute and needs a clear patch of floor.";

function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

/** Countdown or progress while a run is pending or under way. */
function ActiveRun({ status }: { status: CalibrationStatus }) {
  if (status.phase === CalibrationPhase.SCHEDULED) {
    return <Countdown startAtUnixNs={status.startAtUnixNs} />;
  }
  return (
    <VStack gap={2}>
      <ProgressBar label="Calibration progress" value={status.progress * 100} hasValueLabel />
      {status.message !== "" && <Text type="supporting">{status.message}</Text>}
    </VStack>
  );
}

export function CalibrationPanel() {
  const status = useTopic(topics.calibrationStatus);
  // A selector: the pose arrives at 60 Hz, tracking changes rarely.
  const tracking = useTopicSelector(topics.spatialPhonePose, (sample) => sample?.tracking);
  const connection = useConnectionState();
  const presence = usePresence();
  const blocked = calibrationAvailability(useTopic(topics.controlState), presence);
  const clock = useHubClock();
  const start = useCall(topics.calibrationStart);
  const cancel = useCall(topics.calibrationCancel);

  const [delay, setDelay] = useState<StartDelay>("now");
  const [customDelaySeconds, setCustomDelaySeconds] = useState(120);
  const [isConfirming, setIsConfirming] = useState(false);
  const [error, setError] = useState<string>();
  const [isPending, startTransition] = useTransition();

  const phase = status?.phase ?? CalibrationPhase.UNSPECIFIED;
  // The hub keeps the last status while the robot is away; a run it reported
  // as under way is not, so it is not shown as live or offered to cancel.
  const isRobotOnline = presence.robot !== undefined;
  const isActive =
    isRobotOnline && (phase === CalibrationPhase.SCHEDULED || phase === CalibrationPhase.RUNNING);
  const delaySeconds =
    START_DELAYS.find((option) => option.value === delay)?.seconds ?? customDelaySeconds;
  const isClockMissing = delaySeconds > 0 && clock === undefined;

  function run(action: () => Promise<void>, onSettled?: () => void) {
    startTransition(async () => {
      try {
        await action();
        setError(undefined);
      } catch (caught) {
        setError(errorMessage(caught));
      }
      onSettled?.();
    });
  }

  function confirmStart() {
    run(
      () =>
        start({
          startAtUnixNs:
            delaySeconds > 0 && clock !== undefined
              ? unixMsToNs(clock.now() + delaySeconds * 1000)
              : 0n,
        }),
      () => setIsConfirming(false),
    );
  }

  if (connection !== "connected") {
    return (
      <VStack padding={4}>
        <EmptyState
          isCompact
          title="Not connected to the hub"
          description="Calibration can be started once the dashboard reconnects."
        />
      </VStack>
    );
  }

  const { label, tone } = PHASES[phase];
  const isTracking = tracking === TrackingState.TRACKING;

  return (
    <VStack padding={4} gap={5}>
      <HStack gap={2} align="center" justify="between">
        <StatusLabel
          label={label}
          tone={isRobotOnline ? tone : "neutral"}
          isPulsing={isActive && phase === CalibrationPhase.RUNNING}
        />
        <InfoTip label="About calibration" content={ABOUT} />
      </HStack>

      {status !== undefined && isActive && <ActiveRun status={status} />}
      {/* The status above already says Failed; the robot's reason is enough under it. */}
      {phase === CalibrationPhase.FAILED && status?.message !== "" && (
        <Text type="supporting">{status?.message}</Text>
      )}
      {phase === CalibrationPhase.SUCCEEDED && <FittedResults message={status?.message ?? ""} />}
      {isRobotOnline && !isActive && <WheelResponse />}
      {error !== undefined && (
        <Banner
          status="error"
          title="The hub did not accept that"
          description={error}
          isDismissable
          onDismiss={() => setError(undefined)}
        />
      )}

      {isActive ? (
        <Button
          label="Cancel calibration"
          isLoading={isPending}
          onClick={() => run(() => cancel({}))}
        />
      ) : blocked !== null ? (
        <EmptyState isCompact title={blocked.title} description={blocked.description} />
      ) : !isTracking ? (
        <EmptyState
          isCompact
          title="Waiting for the phone to track the room"
          description="Calibration measures the robot through the phone. Mount it and wait for Tracking above the room view."
        />
      ) : (
        <VStack gap={3}>
          <SegmentedControl
            label="When to start"
            value={delay}
            onChange={(value) => {
              const option = START_DELAYS.find((candidate) => candidate.value === value);
              if (option !== undefined) setDelay(option.value);
            }}
            layout="fill"
          >
            {START_DELAYS.map((option) => (
              <SegmentedControlItem key={option.value} value={option.value} label={option.label} />
            ))}
          </SegmentedControl>
          {delay === "custom" && (
            <NumericField
              label="Start after"
              units="s"
              value={customDelaySeconds}
              onCommit={setCustomDelaySeconds}
              step={5}
              min={5}
              max={3600}
              fractionDigits={0}
            />
          )}
          <Button
            label={delaySeconds > 0 ? "Schedule calibration" : "Start calibration"}
            variant="primary"
            isDisabled={isClockMissing}
            tooltip={isClockMissing ? "Waiting for the hub clock to schedule a start" : undefined}
            onClick={() => setIsConfirming(true)}
          />
        </VStack>
      )}

      <AlertDialog
        isOpen={isConfirming}
        onOpenChange={setIsConfirming}
        title={delaySeconds > 0 ? "Schedule calibration?" : "Start calibration?"}
        description={`${delaySeconds > 0 ? "When the countdown ends, the robot" : "The robot"} will drive on its own: straight runs and spins in place at several speeds. Clear the floor around it and keep the phone mounted. Stop robot halts it at any time.`}
        actionLabel={delaySeconds > 0 ? "Schedule" : "Start driving"}
        actionVariant="primary"
        isActionLoading={isPending}
        onAction={confirmStart}
      />
    </VStack>
  );
}

function WheelResponse() {
  const params = useTopic(topics.driveParams);
  const publish = usePublish(topics.driveParams);
  const response = useWheelResponse();
  const [failed, setFailed] = useState(false);
  const sample = response?.sample;
  const delta = (ratio: number) => ((ratio - 1) * 100).toFixed(1) + "%";
  return (
    <VStack gap={3}>
      <Switch
        label="Adaptive trim"
        description="Straight forward travel only. Reduces the faster wheel by up to 4%. Never starts calibration."
        value={params?.adaptiveTrim ?? false}
        isDisabled={!params}
        onChange={(adaptiveTrim) => {
          if (params) setFailed(!publish({ ...params, adaptiveTrim }));
        }}
        status={
          failed
            ? { type: "error", message: "Could not send the setting. Check the connection." }
            : undefined
        }
      />
      {sample?.checkCalibration && (
        <Banner
          status="warning"
          title="Check wheel grip and phone mount"
          description="Wheel response differs from the model. Inspect the robot first. Calibrate only when the test area is clear."
        />
      )}
      <VStack gap={1}>
        <Text type="label">Wheel response</Text>
        {sample ? (
          <>
            <Text type="supporting">
              Left {delta(sample.leftRatio)} · Right {delta(sample.rightRatio)} vs model
            </Text>
            <Text type="supporting" color="secondary">
              {sample.windows} samples · spread {(100 * sample.spread).toFixed(1)}%
            </Text>
            {params?.adaptiveTrim && response.trim ? (
              <Text type="supporting">
                Forward trim · {sample.leftTrim > 0 ? "left" : "right"} −
                {(100 * Math.max(sample.leftTrim, sample.rightTrim)).toFixed(1)}%
              </Text>
            ) : (
              !sample.checkCalibration && (
                <Text type="supporting" color="secondary">
                  {sample.windows < 5 || sample.spread > 0.04
                    ? "Waiting for consistent readings"
                    : "Monitoring wheel response"}
                </Text>
              )
            )}
          </>
        ) : (
          <Text type="supporting" color="secondary">
            Waiting for steady forward travel with phone tracking and a calibrated mount.
          </Text>
        )}
      </VStack>
    </VStack>
  );
}
