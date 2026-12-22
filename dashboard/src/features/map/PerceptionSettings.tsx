import { useState } from "react";
import { HStack } from "@astryxdesign/core/HStack";
import { SegmentedControl, SegmentedControlItem } from "@astryxdesign/core/SegmentedControl";
import { Selector } from "@astryxdesign/core/Selector";
import { Slider } from "@astryxdesign/core/Slider";
import { Text } from "@astryxdesign/core/Text";
import { VStack } from "@astryxdesign/core/VStack";

import type { PerceptionConfig } from "../../gen/proto/jbot/v1/perception_pb";
import { topics, usePublish } from "../../sync";
import {
  backendOf,
  editedConfig,
  effectiveConfig,
  FRAME_SIDES,
  SERVER_MODELS,
} from "./perceptionConfig";
import type { BackendChoice } from "./perceptionConfig";

const RATES = [2, 5, 10, 15, 20, 24, 30] as const;
const NO_LIMIT = "0";

function withCurrent(values: readonly number[], current: number): number[] {
  return values.includes(current) ? [...values] : [...values, current].sort((a, b) => a - b);
}

interface PerceptionSettingsProps {
  config: PerceptionConfig | undefined;
  /** Whether an inference service is on the hub to run server detection. */
  hasServer: boolean;
  isConnected: boolean;
}

/**
 * Where detection runs and how the camera feeds it, as `perception/config`.
 * Every edit republishes the whole retained message.
 */
export function PerceptionSettings({ config, hasServer, isConnected }: PerceptionSettingsProps) {
  const publish = usePublish(topics.perceptionConfig);
  const current = effectiveConfig(config);
  const [draftConfidence, setDraftConfidence] = useState<number | null>(null);
  const change = (edit: Parameters<typeof editedConfig>[1]) => publish(editedConfig(config, edit));
  const isServer = current.backend === "server";
  const offline = isConnected ? undefined : "Not connected to the hub";
  const serverOnly = offline ?? (isServer ? undefined : "Only for server detection");

  return (
    <VStack gap={3}>
      <VStack gap={1}>
        <SegmentedControl
          label="Detection"
          size="sm"
          layout="fill"
          value={current.backend}
          onChange={(value) => change({ backend: backendOf(value as BackendChoice) })}
          isDisabled={offline !== undefined}
          disabledMessage={offline}
        >
          <SegmentedControlItem value="off" label="Off" />
          <SegmentedControlItem value="on-device" label="On-device" />
          <SegmentedControlItem
            value="server"
            label="Server"
            isDisabled={!hasServer && !isServer}
          />
        </SegmentedControl>
        {!hasServer && (
          <Text type="supporting" color="secondary">
            {isServer
              ? "No inference service is on the hub, so nothing is detected."
              : "Server needs the inference service on the hub."}
          </Text>
        )}
      </VStack>
      <Slider
        label="Confidence"
        value={draftConfidence ?? current.confidence}
        min={0.05}
        max={0.95}
        step={0.05}
        formatValue={(value) => `${String(Math.round(value * 100))}%`}
        valueDisplay="text"
        onChange={(value: number) => setDraftConfidence(value)}
        onChangeEnd={(value: number) => {
          setDraftConfidence(null);
          change({ confidenceThreshold: value });
        }}
        isDisabled={offline !== undefined || current.backend === "off"}
        disabledMessage={offline ?? "Detection is off"}
        width="100%"
      />
      <HStack gap={2}>
        <Selector
          label="Model"
          size="sm"
          value={current.model === "" ? undefined : current.model}
          placeholder="Default"
          options={SERVER_MODELS.map((model) => ({ value: model, label: model }))}
          onChange={(model) => change({ model })}
          isDisabled={serverOnly !== undefined}
          disabledMessage={
            current.backend === "on-device" ? "The phone runs its built-in yolo26n" : serverOnly
          }
          width="100%"
        />
        <Selector
          label={isServer ? "Upload rate" : "iPhone rate"}
          size="sm"
          value={String(current.maxFps)}
          options={[
            ...withCurrent(RATES, current.maxFps)
              .filter((rate) => rate > 0 && (!isServer || rate <= 15))
              .map((rate) => ({ value: String(rate), label: `${String(rate)} fps` })),
            ...(isServer || current.backend === "off"
              ? [{ value: NO_LIMIT, label: "Auto (≤15 fps)" }]
              : []),
          ]}
          onChange={(rate) =>
            change(isServer ? { maxFps: Number(rate) } : { onDeviceMaxFps: Number(rate) })
          }
          isDisabled={offline !== undefined || current.backend === "off"}
          disabledMessage={offline ?? "Detection is off"}
          width="100%"
        />
      </HStack>
      <Selector
        label="Picture size"
        labelTooltip="Longest side of the frames the phone sends for server detection and this view."
        size="sm"
        value={String(current.frameMaxSide)}
        options={withCurrent(FRAME_SIDES, current.frameMaxSide).map((side) => ({
          value: String(side),
          label: `${String(side)} px`,
        }))}
        onChange={(side) => change({ frameMaxSide: Number(side) })}
        isDisabled={serverOnly !== undefined}
        disabledMessage={serverOnly}
        width="100%"
      />
    </VStack>
  );
}
