import { memo, useEffect, useLayoutEffect, useMemo, useRef } from "react";
import type { RefObject } from "react";
import { useFrame, useThree } from "@react-three/fiber";
import { BufferAttribute, BufferGeometry, DoubleSide, Vector3 } from "three";
import type { Group, Mesh, MeshBasicMaterial, Quaternion, Texture } from "three";

import { floorSection, viewEdges, viewRectangle } from "./frustum";
import type { FieldOfView } from "./frustum";
import { poseBlend } from "./motion";
import { farFaceUvs } from "./picture";
import type { QuarterTurns } from "./picture";
import { useSceneColors } from "./useSceneColors";

/** The camera's place in the room frame: ARKit's camera transform, +Y up, looking along local -Z. */
export interface CameraPose {
  position: Vector3;
  quaternion: Quaternion;
}

/**
 * An upright camera picture for the far face. New pixels in the same texture
 * only need it flagged for upload; a new texture, turn or aspect is a new
 * object.
 */
export interface FacePicture {
  texture: Texture;
  turns: QuarterTurns;
  /** The upright image's width over height. */
  aspect: number;
}

interface PhoneCameraProps {
  camera: RefObject<Group | null>;
  /**
   * Newest measured pose. Written by the caller as samples arrive, which then
   * invalidates the frame; the glyph eases toward it without re-rendering.
   */
  target: RefObject<CameraPose | null>;
  fov: FieldOfView;
  level: number;
  view: "perspective" | "plan";
  /** Where the view meets the floor, within FOOTPRINT_RANGE_M, drawn flat. */
  showFootprint: boolean;
  /** Shown on the far face while set; read every frame, so changing it needs no render. */
  picture?: RefObject<FacePicture | null>;
}

const JUMP_M = 0.6;
/**
 * The glyph spans this much of the view in front of the lens, metres. Deep
 * enough that the far face is about as wide as the robot (21 cm across the
 * wheels with the iPhone wide camera), so it reads as a camera on a small
 * robot rather than a screen beside it, and the picture on it stays legible
 * at the closest orbit zoom.
 */
export const GLYPH_NEAR = 0.03;
export const GLYPH_FAR = 0.16;
/** How far the floor footprint reaches, metres. */
export const FOOTPRINT_RANGE_M = 2;
const FLOOR_LIFT = 0.004;
// A view pyramid cut by a plane has at most five sides.
const SECTION_CAPACITY = 5;
// A unit vertical segment, scaled to the camera's height above the floor.
const DROP_LINE = new Float32Array([0, 0, 0, 0, 1, 0]);

function positions(points: Vector3[]) {
  return new BufferGeometry().setAttribute(
    "position",
    new BufferAttribute(new Float32Array(points.flatMap((point) => point.toArray())), 3),
  );
}

/** The four side faces of the view between `near` and `far` metres. */
function sideFaces(fov: FieldOfView, near: number, far: number) {
  const front = viewRectangle(fov, near);
  const back = viewRectangle(fov, far);
  const faces: Vector3[] = [];
  for (let i = 0; i < 4; i++) {
    const next = (i + 1) % 4;
    const [a, b, c, d] = [front[i], back[i], back[next], front[next]];
    if (a && b && c && d) faces.push(a, b, c, a, c, d);
  }
  return positions(faces);
}

/** The far face as its own quad, with UVs in camera axes (u along +X, v along +Y). */
function farFace(fov: FieldOfView, far: number) {
  const [bottomLeft, bottomRight, topRight, topLeft] = viewRectangle(fov, far);
  const geometry = positions(
    bottomLeft && bottomRight && topRight && topLeft
      ? [bottomLeft, bottomRight, topRight, bottomLeft, topRight, topLeft]
      : [],
  );
  geometry.setAttribute(
    "uv",
    new BufferAttribute(new Float32Array([0, 0, 1, 0, 1, 1, 0, 0, 1, 1, 0, 1]), 2),
  );
  return geometry;
}

/** A small triangle standing on the far face's top edge: the camera's +Y. */
function upTick(fov: FieldOfView, far: number) {
  const [, , topRight, topLeft] = viewRectangle(fov, far);
  if (!topRight || !topLeft) return positions([]);
  const width = topRight.x - topLeft.x;
  return positions([
    new Vector3(-width * 0.1, topLeft.y, -far),
    new Vector3(width * 0.1, topLeft.y, -far),
    new Vector3(0, topLeft.y + width * 0.12, -far),
  ]);
}

function sectionGeometry() {
  const geometry = new BufferGeometry().setAttribute(
    "position",
    new BufferAttribute(new Float32Array(SECTION_CAPACITY * 3), 3),
  );
  const fan = [];
  for (let i = 1; i < SECTION_CAPACITY - 1; i++) fan.push(0, i, i + 1);
  return { fill: geometry.clone().setIndex(fan), edge: geometry };
}

/**
 * The phone camera at its full measured pose, as one compact truncated
 * pyramid opening along the view with an "up" tick, so yaw, pitch and roll
 * read at a glance. In perspective a drop line and floor dot show its height;
 * the floor footprint is a flat, faint wedge.
 */
export const PhoneCamera = memo(function PhoneCamera({
  camera,
  target,
  fov,
  level,
  view,
  showFootprint,
  picture,
}: PhoneCameraProps) {
  const colors = useSceneColors();
  const invalidate = useThree((state) => state.invalidate);
  const drop = useRef<Group>(null);
  const shapes = useMemo(
    () => ({
      faces: sideFaces(fov, GLYPH_NEAR, GLYPH_FAR),
      edges: positions(viewEdges(fov, GLYPH_NEAR, GLYPH_FAR).flat()),
      far: farFace(fov, GLYPH_FAR),
      tick: upTick(fov, GLYPH_FAR),
    }),
    [fov],
  );
  const pictureFace = useMemo(() => farFace(fov, GLYPH_FAR), [fov]);
  useEffect(() => () => pictureFace.dispose(), [pictureFace]);
  const plainFace = useRef<Mesh>(null);
  const pictureMesh = useRef<Mesh>(null);
  const pictureMaterial = useRef<MeshBasicMaterial>(null);
  const shownPicture = useRef<{ picture: FacePicture | null; face: BufferGeometry | null }>({
    picture: null,
    face: null,
  });
  const section = useMemo(sectionGeometry, []);
  useEffect(
    () => () => {
      for (const geometry of Object.values(shapes)) geometry.dispose();
    },
    [shapes],
  );
  useEffect(
    () => () => {
      section.fill.dispose();
      section.edge.dispose();
    },
    [section],
  );
  const placed = useRef({ ready: false, stale: true });

  useLayoutEffect(() => {
    placed.current.stale = true;
    invalidate();
  }, [fov, level, view, showFootprint, invalidate]);

  useFrame((state, dt) => {
    const body = camera.current;
    const goal = target.current;
    if (!body || !goal) return;
    const flags = placed.current;
    const distance = body.position.distanceTo(goal.position);
    const angle = body.quaternion.angleTo(goal.quaternion);
    if (!flags.ready || distance > JUMP_M || (distance < 0.0003 && angle < 0.001)) {
      if (!flags.ready || distance > 0 || angle > 0) flags.stale = true;
      body.position.copy(goal.position);
      body.quaternion.copy(goal.quaternion);
      flags.ready = true;
    } else {
      const t = poseBlend(Math.min(dt, 0.05));
      body.position.lerp(goal.position, t);
      body.quaternion.slerp(goal.quaternion, t);
      flags.stale = true;
      state.invalidate();
    }
    if (!flags.stale) return;
    flags.stale = false;
    body.updateMatrixWorld();
    if (drop.current) {
      drop.current.position.set(body.position.x, level, body.position.z);
      drop.current.scale.set(1, Math.max(0.001, body.position.y - level), 1);
    }
    const hull = showFootprint ? floorSection(fov, FOOTPRINT_RANGE_M, body.matrixWorld, level) : [];
    const count = Math.min(hull.length, SECTION_CAPACITY);
    for (const geometry of [section.fill, section.edge]) {
      const position = geometry.getAttribute("position") as BufferAttribute;
      hull.slice(0, count).forEach(([x, z], i) => position.setXYZ(i, x, level + FLOOR_LIFT, z));
      position.needsUpdate = true;
      geometry.computeBoundingSphere();
    }
    section.fill.setDrawRange(0, Math.max(0, count - 2) * 3);
    section.edge.setDrawRange(0, count < 3 ? 0 : count);
  }, -3);

  useFrame(() => {
    const next = picture?.current ?? null;
    const shown = shownPicture.current;
    if (next === shown.picture && pictureFace === shown.face) return;
    shown.picture = next;
    shown.face = pictureFace;
    const material = pictureMaterial.current;
    if (plainFace.current) plainFace.current.visible = next === null;
    if (pictureMesh.current) pictureMesh.current.visible = next !== null;
    if (next === null || !material) return;
    material.map = next.texture;
    material.needsUpdate = true;
    const faceAspect = Math.tan(fov.x / 2) / Math.tan(fov.y / 2);
    const uv = pictureFace.getAttribute("uv") as BufferAttribute;
    uv.set(farFaceUvs(next.turns, next.aspect, faceAspect));
    uv.needsUpdate = true;
  }, -3);

  const ink = colors.edge;
  return (
    <>
      <group ref={camera}>
        <mesh geometry={shapes.faces} renderOrder={3}>
          <meshBasicMaterial
            color={ink}
            transparent
            opacity={0.14}
            side={DoubleSide}
            depthWrite={false}
          />
        </mesh>
        <mesh ref={plainFace} geometry={shapes.far} renderOrder={3}>
          <meshBasicMaterial
            color={ink}
            transparent
            opacity={0.2}
            side={DoubleSide}
            depthWrite={false}
          />
        </mesh>
        <mesh ref={pictureMesh} geometry={pictureFace} renderOrder={3} visible={false}>
          <meshBasicMaterial ref={pictureMaterial} side={DoubleSide} toneMapped={false} />
        </mesh>
        <lineSegments geometry={shapes.edges} renderOrder={3}>
          <lineBasicMaterial color={ink} transparent opacity={0.9} />
        </lineSegments>
        <mesh geometry={shapes.tick} renderOrder={3}>
          <meshBasicMaterial color={ink} side={DoubleSide} />
        </mesh>
      </group>
      {view === "perspective" && (
        <group ref={drop}>
          <lineSegments renderOrder={2}>
            <bufferGeometry>
              <bufferAttribute attach="attributes-position" args={[DROP_LINE, 3]} />
            </bufferGeometry>
            <lineBasicMaterial color={ink} transparent opacity={0.6} />
          </lineSegments>
          <mesh rotation-x={-Math.PI / 2} position-y={FLOOR_LIFT} renderOrder={2}>
            <circleGeometry args={[0.012, 20]} />
            <meshBasicMaterial color={ink} transparent opacity={0.8} depthWrite={false} />
          </mesh>
        </group>
      )}
      {showFootprint && (
        <>
          <mesh geometry={section.fill} renderOrder={-1}>
            <meshBasicMaterial
              color={ink}
              transparent
              opacity={0.1}
              side={DoubleSide}
              depthWrite={false}
            />
          </mesh>
          <lineLoop geometry={section.edge} renderOrder={-1}>
            <lineBasicMaterial color={ink} transparent opacity={0.35} depthWrite={false} />
          </lineLoop>
        </>
      )}
    </>
  );
});
