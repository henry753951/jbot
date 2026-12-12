import { useRef } from "react";
import type { RefObject } from "react";
import { useFrame } from "@react-three/fiber";
import type { Group } from "three";

import { TrackingState } from "../gen/proto/jbot/v1/spatial_pb";
import { GroundMarker } from "./GroundMarker";
import { JetBot } from "./JetBot";
import { angleDelta, poseBlend } from "./motion";
import { Trail } from "./Trail";
import { useSceneColors } from "./useSceneColors";

/** A pose on the floor of the room frame: metres, and radians about +Y with zero facing -Z. */
export interface GroundPose {
  x: number;
  z: number;
  heading: number;
}

interface RobotMarkerProps {
  robot: RefObject<Group | null>;
  /**
   * Newest measured pose. Written by the caller as samples arrive, which then
   * invalidates the frame; the marker eases toward it without re-rendering.
   */
  target: RefObject<GroundPose | null>;
  level: number;
  tracking: TrackingState;
  showHeading: boolean;
}

/** Further than this between samples is a relocalization, not motion: jump instead of gliding. */
const JUMP_M = 0.6;

export function RobotMarker({ robot, target, level, tracking, showHeading }: RobotMarkerProps) {
  const colors = useSceneColors();
  const limited = tracking === TrackingState.LIMITED;
  const searching = tracking === TrackingState.RELOCALIZING;
  const accent = limited ? colors.limited : searching ? colors.searching : colors.marker;
  const shown = useRef<TrackingState>(undefined);

  useFrame((state, dt) => {
    const body = robot.current;
    const goal = target.current;
    if (!body || !goal) return;
    const { x, z, heading } = goal;
    const dx = x - body.position.x;
    const dz = z - body.position.z;
    const turn = angleDelta(body.rotation.y, heading);
    const settled = Math.abs(dx) + Math.abs(dz) < 0.0003 && Math.abs(turn) < 0.001;
    if (settled || shown.current !== tracking || Math.hypot(dx, dz) > JUMP_M) {
      body.position.set(x, level, z);
      body.rotation.set(0, heading, 0);
      shown.current = tracking;
      if (!settled) state.invalidate();
      return;
    }
    const t = poseBlend(Math.min(dt, 0.05));
    body.position.set(body.position.x + dx * t, level, body.position.z + dz * t);
    body.rotation.set(0, body.rotation.y + turn * t, 0);
    state.invalidate();
  }, -3);

  return (
    <>
      <group ref={robot}>
        <JetBot accent={accent} />
        <GroundMarker
          accent={accent}
          limited={limited}
          searching={searching}
          showHeading={showHeading}
        />
      </group>
      {tracking === TrackingState.TRACKING && <Trail robot={robot} color={colors.edge} />}
    </>
  );
}
