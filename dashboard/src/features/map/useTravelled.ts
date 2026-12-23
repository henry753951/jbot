import { useState } from "react";
import { Vector2 } from "three";

import { ControlMode } from "../../gen/proto/jbot/v1/control_pb";
import { TrackingState } from "../../gen/proto/jbot/v1/spatial_pb";
import { topics, useTopic, useTopicListener, useTopicSelector } from "../../sync";
import { nearestOnPath } from "./follower";
import { isSamePath } from "./navigator";
import { robotGroundPose } from "./robotGroundPose";

/** Enough for the line to shrink smoothly without rendering at the pose rate. */
const STEP_M = 0.03;
const OFF_PATH_M = 0.25;

/**
 * How far along `path` a robot driving itself has come, in metres, on every
 * page that shows the route. Starts over when the line changes.
 */
export function useTravelled(path: readonly Vector2[], roomId: string): number {
  const mount = useTopic(topics.spatialPhoneMount);
  const isDriving = useTopicSelector(
    topics.controlState,
    (state) => state?.mode === ControlMode.AUTONOMOUS,
  );
  const [travelled, setTravelled] = useState({ path, alongM: 0 });
  const alongM = isSamePath(path, travelled.path) ? travelled.alongM : 0;
  useTopicListener(
    topics.spatialPhonePose,
    ({ pose, tracking, roomId: poseRoom }) => {
      const { position, orientation } = pose ?? {};
      if (!position || !orientation || tracking !== TrackingState.TRACKING || poseRoom !== roomId)
        return;
      const { x, z } = robotGroundPose({ position, orientation }, mount);
      const nearest = nearestOnPath(new Vector2(x, z), path, alongM, alongM + 0.5);
      if (nearest.distanceM < OFF_PATH_M && nearest.alongM - alongM >= STEP_M)
        setTravelled({ path, alongM: nearest.alongM });
    },
    { isSubscribed: isDriving && path.length > 1 },
  );
  return alongM;
}
