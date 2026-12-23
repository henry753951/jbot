import { useEffectEvent, useLayoutEffect, useRef } from "react";
import type { ComponentRef, RefObject } from "react";
import { MathUtils, MOUSE, PerspectiveCamera, Spherical, TOUCH, Vector3 } from "three";
import type { Box3, Group } from "three";
import { OrbitControls } from "@react-three/drei";
import { useFrame, useThree } from "@react-three/fiber";

import { angleDelta } from "../../scene/motion";
import { placeCamera } from "./framing";
import type { CameraView } from "./framing";

const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)");

/** From behind and above the robot, looking the way it faces. */
const CHASE_POLAR = 1.05;
/** Slower than the follow itself, so pulsed turns do not jerk the view. */
const CHASE_TURN_RATE = 3;

interface CameraControlsProps {
  bounds: Box3;
  frameKey: string;
  view: CameraView;
  follow: boolean;
  /** Changing it flies back to the framed view. */
  resetKey: number;
  robot: RefObject<Group | null>;
}

/**
 * Keeps depth precision at the floor finer than the millimetre gaps between
 * floor, grid, shadows and markers. A fixed 2 cm near plane leaves several
 * millimetres of depth resolution at the 25-70 m the plan view sits at, and
 * those layers then z-fight and flicker as the robot moves.
 */
function fitDepthRange(camera: PerspectiveCamera, target: Vector3, bounds: Box3) {
  const distance = camera.position.distanceTo(target);
  const clearance = bounds.distanceToPoint(camera.position);
  const near = Math.max(0.01, distance * 0.03, clearance * 0.8);
  const far = distance + bounds.min.distanceTo(bounds.max) * 2 + 60;
  if (Math.abs(near - camera.near) < camera.near * 0.02 && Math.abs(far - camera.far) < 1) return;
  camera.near = near;
  camera.far = far;
  camera.updateProjectionMatrix();
}

export function CameraControls({
  bounds,
  frameKey,
  view,
  follow,
  resetKey,
  robot,
}: CameraControlsProps) {
  const controls = useRef<ComponentRef<typeof OrbitControls>>(null);
  const { size, invalidate } = useThree();
  const dragging = useRef(false);
  const aspect = size.width / size.height;
  const animation = useRef({
    initialized: false,
    active: false,
    following: false,
    offset: new Vector3(),
    goal: new Vector3(),
    orbit: new Spherical(),
    end: new Spherical(),
    fov: 38,
  });

  const frame = useEffectEvent(() => {
    const orbit = controls.current;
    if (!orbit || !(orbit.object instanceof PerspectiveCamera)) return;
    const camera = orbit.object;
    const flight = animation.current;
    const fit = placeCamera(bounds, view, aspect);
    flight.goal.copy(fit.target);
    flight.end.setFromVector3(fit.direction).radius = fit.distance;
    flight.fov = fit.fov;
    flight.active = true;
    flight.following = false;
    if (!flight.initialized) {
      orbit.target.copy(fit.target);
      camera.position.copy(fit.direction).multiplyScalar(fit.distance).add(fit.target);
      camera.fov = fit.fov;
      camera.updateProjectionMatrix();
      flight.initialized = true;
      orbit.update();
    }
    invalidate();
  });
  // Frames once the canvas has a size and again when the room or the view
  // changes, never on a resize: that would throw away the user's orbit and zoom.
  const isLaidOut = size.width > 0 && size.height > 0;
  useLayoutEffect(() => {
    if (isLaidOut) frame();
  }, [frameKey, view, follow, resetKey, isLaidOut]);

  useFrame((state, delta) => {
    const orbit = controls.current;
    if (!orbit || !(orbit.object instanceof PerspectiveCamera)) return;
    const camera = orbit.object;
    const flight = animation.current;
    const { offset, goal, end } = flight;
    fitDepthRange(camera, orbit.target, bounds);
    const following = follow && robot.current !== null;
    if (following && robot.current) {
      goal.copy(robot.current.position);
      goal.y += 0.08;
      if (!flight.following) {
        end.radius = 0.68 / Math.tan(MathUtils.degToRad(flight.fov / 2));
        flight.active = true;
        flight.following = true;
      }
      if (view === "orbit") {
        // Robot forward is (-sin, -cos) of its yaw, so straight behind it is the yaw itself.
        end.theta = robot.current.rotation.y;
        end.phi = CHASE_POLAR;
      }
    }
    if (!flight.active && !following) return;
    // With reduced motion, view changes and follow cut instead of flying.
    const t = reducedMotion.matches ? 1 : 1 - Math.exp(-Math.min(delta, 0.04) * 10);
    offset.subVectors(camera.position, orbit.target);
    if (flight.active) {
      const current = flight.orbit.setFromVector3(offset);
      const turn = angleDelta(current.theta, end.theta);
      const done =
        Math.abs(turn) +
          Math.abs(current.phi - end.phi) +
          Math.abs(camera.fov - flight.fov) +
          Math.abs(current.radius - end.radius) <
          0.002 &&
        (following || orbit.target.distanceToSquared(goal) < 1e-6);
      const blend = done ? 1 : t;
      // Interpolate the visible span, so narrowing the plan lens doesn't zoom out mid-flight.
      const span = MathUtils.lerp(
        current.radius * Math.tan(MathUtils.degToRad(camera.fov / 2)),
        end.radius * Math.tan(MathUtils.degToRad(flight.fov / 2)),
        blend,
      );
      camera.fov = MathUtils.lerp(camera.fov, flight.fov, blend);
      camera.updateProjectionMatrix();
      current.radius = span / Math.tan(MathUtils.degToRad(camera.fov / 2));
      current.theta += turn * blend;
      current.phi = MathUtils.lerp(current.phi, end.phi, blend);
      offset.setFromSpherical(current);
      flight.active = !done;
    }
    let turning = false;
    if (following && view === "orbit" && !flight.active && !dragging.current) {
      const current = flight.orbit.setFromVector3(offset);
      const turn = angleDelta(current.theta, end.theta);
      turning = Math.abs(turn) > 0.002;
      current.theta += reducedMotion.matches
        ? turn
        : turn * (1 - Math.exp(-Math.min(delta, 0.04) * CHASE_TURN_RATE));
      offset.setFromSpherical(current);
    }
    const moving = orbit.target.distanceToSquared(goal) > 1e-7;
    orbit.target.lerp(goal, moving && (flight.active || following) ? t : 1);
    camera.position.copy(orbit.target).add(offset);
    orbit.update();
    fitDepthRange(camera, orbit.target, bounds);
    if (flight.active || moving || turning) state.invalidate();
  }, -2);

  const top = view === "top";
  return (
    <OrbitControls
      ref={controls}
      makeDefault
      enableDamping={!reducedMotion.matches}
      dampingFactor={0.12}
      enableRotate={!top}
      enablePan={!follow}
      screenSpacePanning={false}
      mouseButtons={{ LEFT: top ? MOUSE.PAN : MOUSE.ROTATE, MIDDLE: MOUSE.DOLLY, RIGHT: MOUSE.PAN }}
      touches={{ ONE: top ? TOUCH.PAN : TOUCH.ROTATE, TWO: TOUCH.DOLLY_PAN }}
      minDistance={top ? 1.8 : 0.42}
      maxDistance={Math.max(80, (bounds.min.distanceTo(bounds.max) * 12) / Math.min(aspect, 1))}
      maxPolarAngle={Math.PI / 2 - 0.12}
      onStart={() => {
        dragging.current = true;
        if (!top) animation.current.active = false;
      }}
      onEnd={() => {
        dragging.current = false;
        invalidate();
      }}
    />
  );
}
