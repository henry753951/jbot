import { useState } from "react";

import { ControlMode } from "../../gen/proto/jbot/v1/control_pb";
import { Role, topics, useCall, useTopicListener, useTopicSelector } from "../../sync";
import type { Hold } from "./navigator";
import type { Navigation, TripEnd } from "./useNavigation";

const HOLDS: Record<Hold, string> = {
  position: "Paused · phone is finding its position",
  depth: "Paused · turn on Depth on the iPhone",
  route: "Finding a way…",
  obstacle: "Obstacle ahead · finding a way round",
  looking: "Looking whether the way is clear now",
};

const ENDS: Record<TripEnd, string> = {
  arrived: "Arrived · tap the next destination",
  "as-close-as-possible": "Stopped as close as it can get · the way on is blocked",
  stuck: "Stopped · the robot is not moving, check its wheels",
  "gave-up": "Stopped · could not continue for 20 s",
  hidden: "Stopped · keep this page visible while driving",
};

/**
 * A trip to a tapped destination: takes the robot into AUTONOMOUS with this
 * dashboard as pilot, and back to MANUAL when it ends. Anyone else changing the
 * mode, the e-stop included, ends the trip.
 */
export function useTrip(isActive: boolean, onArrived: () => void) {
  const setMode = useCall(topics.controlSetMode);
  const isPilot = useTopicSelector(
    topics.controlState,
    (state) => state?.mode === ControlMode.AUTONOMOUS && state.pilot?.role === Role.DASHBOARD,
  );
  const [phase, setPhase] = useState<"idle" | "starting" | "driving">("idle");
  const [hold, setHold] = useState<Hold>();
  const [message, setMessage] = useState("");

  async function start() {
    setPhase("starting");
    setHold(undefined);
    setMessage("");
    try {
      await setMode({ mode: ControlMode.AUTONOMOUS });
      setPhase("driving");
    } catch (caught) {
      setPhase("idle");
      setMessage(caught instanceof Error ? caught.message : String(caught));
    }
  }

  function end(reason: string) {
    setPhase("idle");
    setHold(undefined);
    setMessage(reason);
    // Refused only when the robot has already left AUTONOMOUS, e.g. by the e-stop.
    setMode({ mode: ControlMode.MANUAL }).catch(() => undefined);
  }

  useTopicListener(
    topics.controlState,
    ({ mode }) => {
      if (phase !== "driving" || mode === ControlMode.AUTONOMOUS) return;
      setPhase("idle");
      setHold(undefined);
      setMessage("Stopped · the robot left Autonomous");
    },
    { replayLatest: false },
  );

  const isDriving = phase === "driving" && isPilot;
  const navigation: Navigation | undefined = isActive
    ? {
        isDriving,
        onHold: setHold,
        onEnd: (reason) => {
          end(ENDS[reason]);
          if (reason === "arrived") onArrived();
        },
      }
    : undefined;
  return {
    navigation,
    isBusy: phase !== "idle",
    isStarting: phase === "starting",
    status: isDriving ? (hold ? HOLDS[hold] : "Driving to the destination") : message,
    start,
    stop: () => end("Stopped"),
  };
}
