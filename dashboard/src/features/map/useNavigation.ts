import { useCallback, useEffect, useEffectEvent, useRef } from "react";
import { Vector2 } from "three";

import { TrackingState } from "../../gen/proto/jbot/v1/spatial_pb";
import type { GroundPose } from "../../scene/RobotMarker";
import { topics, usePublish, useTopic, useTopicListener } from "../../sync";
import type { Scan } from "./LiveSurface";
import { Navigator } from "./navigator";
import type { Hold, NavigationStep } from "./navigator";
import { robotGroundPose } from "./robotGroundPose";

/** Well inside the robot's command timeout, like manual driving. */
const COMMAND_PERIOD_MS = 50;

export type TripEnd = NonNullable<NavigationStep["finished"]> | "hidden";

export interface Navigation {
  /** Whether the robot has accepted this dashboard as its pilot for a trip. */
  isDriving: boolean;
  onHold: (hold: Hold | undefined) => void;
  onEnd: (reason: TripEnd) => void;
}

/**
 * Drives the robot along `path` while `navigation.isDriving`, and ends with a
 * standstill however it ends. The robot's command timeout remains the backstop
 * for a closed page or a lost connection. Returns a function giving the robot's
 * position (x, z) while the phone tracks in this room.
 */
export function useNavigation({
  navigation,
  roomId,
  path,
  goal,
  scan,
  level,
  bodyWidthM,
  onReplan,
}: {
  navigation: Navigation | undefined;
  roomId: string;
  path: readonly Vector2[] | undefined;
  goal: Vector2 | undefined;
  scan: Scan | undefined;
  level: number;
  bodyWidthM: number;
  onReplan: () => void;
}): () => Vector2 | undefined {
  const publish = usePublish(topics.driveCommand);
  const mount = useTopic(topics.spatialPhoneMount);
  const pose = useRef<(GroundPose & { receivedAtMs: number }) | undefined>(undefined);
  const isDriving = navigation?.isDriving ?? false;

  useTopicListener(
    topics.spatialPhonePose,
    (sample) => {
      const { position, orientation } = sample.pose ?? {};
      pose.current =
        position &&
        orientation &&
        sample.tracking === TrackingState.TRACKING &&
        sample.roomId === roomId
          ? {
              ...robotGroundPose({ position, orientation }, mount),
              receivedAtMs: performance.now(),
            }
          : undefined;
    },
    { isSubscribed: navigation !== undefined },
  );

  const drive = useEffectEvent((navigator: Navigator) => {
    const step = navigator.step({
      nowMs: performance.now(),
      pose: pose.current,
      depth: scan && { cells: scan.cells, ageMs: scan.ageMs() },
      path,
      goal,
      floorLevel: level,
      bodyWidthM,
    });
    publish({ target: { case: "twist", value: step.twist } });
    navigation?.onHold(step.hold);
    if (step.finished) navigation?.onEnd(step.finished);
    else if (step.replan) onReplan();
  });
  const leave = useEffectEvent(() => navigation?.onEnd("hidden"));

  useEffect(() => {
    if (!isDriving) return;
    const navigator = new Navigator();
    const timer = window.setInterval(() => drive(navigator), COMMAND_PERIOD_MS);
    // Browsers slow timers of hidden pages down to one a second or less.
    const onVisibility = () => {
      if (document.hidden) leave();
    };
    document.addEventListener("visibilitychange", onVisibility);
    return () => {
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", onVisibility);
      publish({ target: { case: "twist", value: {} } });
    };
  }, [isDriving, publish]);

  return useCallback(() => {
    const at = pose.current;
    return at && performance.now() - at.receivedAtMs < 1000 ? new Vector2(at.x, at.z) : undefined;
  }, []);
}
