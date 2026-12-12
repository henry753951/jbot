import { memo, useMemo } from "react";
import { BoxGeometry, CylinderGeometry, SphereGeometry } from "three";
import type { BufferGeometry } from "three";
import { RoundedBoxGeometry } from "three/addons/geometries/RoundedBoxGeometry.js";

import { batch, paint, useGeometry } from "./solids";
import { useSceneColors } from "./useSceneColors";
import type { SceneColors } from "./useSceneColors";

function chassis({ rubber, shell, grid }: SceneColors, accent: string) {
  const parts: BufferGeometry[] = [];
  function add(geometry: BufferGeometry, color: string, x: number, y: number, z: number) {
    const part = geometry.index ? geometry.toNonIndexed() : geometry;
    parts.push(paint(part.translate(x, y, z), color));
  }
  add(new RoundedBoxGeometry(0.138, 0.032, 0.192, 2, 0.014), rubber, 0, 0.046, 0.024);
  add(new RoundedBoxGeometry(0.136, 0.022, 0.184, 2, 0.01), shell, 0, 0.072, 0.024);
  add(new RoundedBoxGeometry(0.106, 0.019, 0.072, 1, 0.006), accent, 0, 0.091, 0.061);
  add(new SphereGeometry(0.018, 12, 8), grid, 0, 0.018, 0.099);
  for (const side of [-1, 1]) {
    const axle = (radius: number, width: number) =>
      new CylinderGeometry(radius, radius, width, 24).rotateZ(Math.PI / 2);
    add(axle(0.04, 0.031), rubber, side * 0.085, 0.04, 0);
    add(axle(0.026, 0.004), shell, side * 0.101, 0.04, 0);
    add(axle(0.013, 0.005), accent, side * 0.104, 0.04, 0);
    for (let i = 0; i < 16; i++) {
      const tread = new BoxGeometry(0.032, 0.003, 0.006)
        .translate(0, 0.04, 0)
        .rotateX((i * Math.PI) / 8);
      add(tread, rubber, side * 0.085, 0.04, 0);
    }
    add(new BoxGeometry(0.012, 0.055, 0.022), grid, side * 0.043, 0.105, -0.035);
  }
  add(new RoundedBoxGeometry(0.158, 0.081, 0.013, 2, 0.006), rubber, 0, 0.158, -0.035);
  add(new RoundedBoxGeometry(0.148, 0.071, 0.003, 1, 0.0015), grid, 0, 0.158, -0.028);
  add(new BoxGeometry(0.15, 0.006, 0.014), accent, 0, 0.12, -0.035);
  for (const x of [0.043, 0.06]) {
    add(new CylinderGeometry(0.007, 0.007, 0.005, 12).rotateX(Math.PI / 2), grid, x, 0.18, -0.043);
  }
  return batch(parts);
}

export const JetBot = memo(function JetBot({ accent }: { accent: string }) {
  const colors = useSceneColors();
  const geometry = useGeometry(useMemo(() => chassis(colors, accent), [colors, accent]));
  return (
    geometry && (
      <mesh geometry={geometry}>
        <meshStandardMaterial vertexColors roughness={0.74} />
      </mesh>
    )
  );
});
