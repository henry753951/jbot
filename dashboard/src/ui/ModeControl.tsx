import { useEffect, useState, useTransition } from "react";
import { Button } from "@astryxdesign/core/Button";
import { Icon } from "@astryxdesign/core/Icon";
import { Popover } from "@astryxdesign/core/Popover";
import { RadioList, RadioListItem } from "@astryxdesign/core/RadioList";
import { StatusDot } from "@astryxdesign/core/StatusDot";
import { Text } from "@astryxdesign/core/Text";
import { VStack } from "@astryxdesign/core/VStack";
import { ChevronDown } from "lucide-react";

import { ControlMode } from "../gen/proto/jbot/v1/control_pb";
import { topics, useCall, useConnectionState, useTopic } from "../sync";
import { estopDescription, isEstopped, modeChoices, modePresentation } from "./control";
import { usePresence } from "./presence";
import styles from "./ModeControl.module.css";

const ERROR_VISIBLE_MS = 6_000;
const SHORT_MODE: Partial<Record<ControlMode, string>> = {
  [ControlMode.UNSPECIFIED]: "Unknown",
  [ControlMode.AUTONOMOUS]: "Auto",
  [ControlMode.CALIBRATION]: "Calib.",
  [ControlMode.ESTOPPED]: "E-stop",
};

/**
 * The robot's control mode in the top bar, and the switch between Manual and
 * Autonomous. Calibrating and e-stopped are shown but cannot be chosen.
 * Hidden while the hub is unreachable.
 */
export function ModeControl() {
  const connection = useConnectionState();
  const control = useTopic(topics.controlState);
  const presence = usePresence();
  const setMode = useCall(topics.controlSetMode);
  const [error, setError] = useState<string>();
  const [isPending, startTransition] = useTransition();

  useEffect(() => {
    if (error === undefined) return;
    const timer = setTimeout(() => setError(undefined), ERROR_VISIBLE_MS);
    return () => clearTimeout(timer);
  }, [error]);

  const { label, tone } = modePresentation(control);
  // While the robot is away the hub still holds its last mode; show it, but not as live.
  const dotTone = presence.robot === undefined ? "neutral" : tone;
  const { selected, choices, lockedReason } = modeChoices(control, presence);

  function choose(value: string) {
    const choice = choices.find((candidate) => candidate.value === value);
    if (choice === undefined || value === selected) return;
    setError(undefined);
    startTransition(async () => {
      try {
        await setMode(choice.request);
      } catch (caught) {
        setError(caught instanceof Error ? caught.message : String(caught));
      }
    });
  }

  // Without the hub the mode is not known; the presence badge says why.
  if (connection !== "connected" || (!presence.robot && !control)) return null;

  return (
    <Popover
      label="Control mode"
      placement="below"
      width={300}
      content={
        <VStack gap={3}>
          {lockedReason !== undefined && (
            <Text type="supporting">
              {control !== undefined && isEstopped(control)
                ? `${estopDescription(control)} ${lockedReason}`
                : lockedReason}
            </Text>
          )}
          <RadioList
            label="Who drives"
            value={selected ?? ""}
            onChange={choose}
            isDisabled={lockedReason !== undefined || isPending}
            status={error === undefined ? undefined : { type: "error", message: error }}
            size="sm"
          >
            {choices.map((choice) => (
              <RadioListItem
                key={choice.value}
                value={choice.value}
                label={choice.label}
                description={choice.disabledReason ?? choice.description}
                isDisabled={choice.disabledReason !== undefined}
              />
            ))}
          </RadioList>
        </VStack>
      }
    >
      <Button
        label={`Control mode: ${label}`}
        tooltip={label + " · 切換控制模式"}
        variant="ghost"
        size="sm"
        isLoading={isPending}
        icon={<StatusDot variant={dotTone} label={label} isPulsing={isPending} />}
        endContent={<Icon icon={ChevronDown} size="sm" />}
      >
        <span className={styles.full}>{label}</span>
        <span className={styles.compact}>
          {SHORT_MODE[control?.mode ?? ControlMode.UNSPECIFIED] ?? label}
        </span>
      </Button>
    </Popover>
  );
}
