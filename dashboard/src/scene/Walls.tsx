import { useMemo, useRef } from "react";
import { useFrame } from "@react-three/fiber";
import { BoxGeometry, Color, Vector3 } from "three";
import type { BufferGeometry, Group } from "three";

import { SurfaceKind } from "../gen/proto/jbot/v1/spatial_pb";
import { wallScale } from "./roomGeometry";
import type { Wall } from "./roomGeometry";
import { batch, paint, useGeometry } from "./solids";
import { SURFACE_COLOR, useSceneColors } from "./useSceneColors";
import type { SceneColors } from "./useSceneColors";

/** Wall thickness in metres. */
export const WALL_DEPTH = 0.1;
const TRIM = 0.035;

function masonry(wall: Wall, colors: SceneColors) {
  const parts: BufferGeometry[] = [];
  const box = (x: number, y: number, w: number, h: number, d: number, color: Color | string) => {
    parts.push(paint(new BoxGeometry(w, h, d).translate(x, y, 0), color));
  };
  const edge = new Color(colors.wall).lerp(new Color(colors.edge), 0.38);
  for (const { left, right, top, bottom } of wall.panels) {
    const x = (left + right) / 2;
    box(x, (bottom + top) / 2, right - left, top - bottom, WALL_DEPTH, colors.wall);
    if (top === wall.height) box(x, top, right - left, 0.018, WALL_DEPTH + 0.004, edge);
  }
  for (const { kind, left, right, top, bottom } of wall.apertures) {
    const tint = new Color(colors[SURFACE_COLOR[kind]]).lerp(new Color(colors.wall), 0.2);
    const depth = WALL_DEPTH + 0.016;
    const x = (left + right) / 2;
    const y = (bottom + top) / 2;
    for (const side of [left, right]) box(side, y, TRIM, top - bottom, depth, tint);
    box(x, top, right - left + TRIM, TRIM, depth, tint);
    box(x, bottom + 0.008, right - left + TRIM, 0.016, depth, tint);
    if (kind === SurfaceKind.WINDOW) {
      box(x, y, 0.022, top - bottom, depth * 0.55, tint);
      box(x, bottom, right - left + 0.09, TRIM, depth + 0.06, tint);
    }
    // A coloured cap on the wall top marks the opening in plan. It sits within
    // the wall's thickness and rises clear of the top trim, so it neither
    // overhangs the faces nor shares a plane with the trim once walls are
    // flattened for the plan view.
    if (wall.height > top)
      box(x, wall.height + 0.006, right - left, 0.024, WALL_DEPTH + 0.008, tint);
  }
  return batch(parts);
}

export function WallSection({ wall }: { wall: Wall }) {
  const colors = useSceneColors();
  const geometry = useGeometry(useMemo(() => masonry(wall, colors), [wall, colors]));
  const group = useRef<Group>(null);
  useFrame(({ camera, controls }) => {
    if (
      !group.current ||
      !controls ||
      !("target" in controls) ||
      !(controls.target instanceof Vector3)
    )
      return;
    group.current.scale.y = wallScale(wall, camera.position, controls.target);
  });
  return (
    geometry && (
      <group ref={group} position={wall.position} quaternion={wall.quaternion}>
        <mesh geometry={geometry}>
          <meshStandardMaterial vertexColors roughness={0.92} />
        </mesh>
      </group>
    )
  );
}
