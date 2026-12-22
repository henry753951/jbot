import { TrackingState } from "../../gen/proto/jbot/v1/spatial_pb";
import { topics, useTopicSelector } from "../../sync";
import { usePresence } from "../../ui/presence";
import { StatusLabel } from "../../ui/StatusLabel";
import type { StatusTone } from "../../ui/StatusLabel";

const PRESENTATION: Record<TrackingState, { label: string; tone: StatusTone; tooltip: string }> = {
  [TrackingState.UNSPECIFIED]: {
    label: "Tracking unknown",
    tone: "neutral",
    tooltip: "The phone has not said whether it is tracking.",
  },
  [TrackingState.NO_MAP]: {
    label: "No room map",
    tone: "neutral",
    tooltip: "Scan the room in the phone app to place the robot in it.",
  },
  [TrackingState.RELOCALIZING]: {
    label: "Relocalizing",
    tone: "accent",
    tooltip: "The phone is matching what it sees to the saved room. Move it slowly.",
  },
  [TrackingState.TRACKING]: {
    label: "Tracking",
    tone: "success",
    tooltip: "The phone knows where it is in the room.",
  },
  [TrackingState.LIMITED]: {
    label: "Tracking limited",
    tone: "warning",
    tooltip: "Low light, fast motion or a featureless view: the position may drift.",
  },
};

const NO_POSE = {
  label: "Position unavailable",
  tone: "neutral",
  tooltip: "The phone app is not sending its position.",
} as const;

const STALE = {
  label: "Last known position",
  tone: "neutral",
  tooltip: "The room view shows where the phone was last seen.",
} as const;

/** How sure the phone is of where it is; re-renders only when that changes. */
export function TrackingStatus() {
  const tracking = useTopicSelector(topics.spatialPhonePose, (sample) => sample?.tracking);
  const isLive = usePresence().phone !== undefined;
  const { label, tone, tooltip } =
    !isLive && tracking !== undefined
      ? STALE
      : tracking === undefined
        ? NO_POSE
        : PRESENTATION[tracking];
  return (
    <StatusLabel
      label={label}
      tone={tone}
      tooltip={tooltip}
      isPulsing={isLive && tracking === TrackingState.RELOCALIZING}
    />
  );
}
