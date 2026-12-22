import { useMemo } from "react";
import { Color } from "three";

import { useSceneColors } from "./useSceneColors";

const vertexShader = `
  varying vec2 floorXZ;
  void main() {
    vec4 world = modelMatrix * vec4(position, 1.);
    floorXZ = world.xz + cameraPosition.xz;
    world.xz = floorXZ;
    gl_Position = projectionMatrix * viewMatrix * world;
  }
`;

const fragmentShader = `
  varying vec2 floorXZ;
  uniform vec3 ink;
  uniform float level;
  float grid(vec2 p, float width) {
    vec2 pixel = max(fwidth(p), vec2(0.0001));
    vec2 dist = abs(fract(p - 0.5) - 0.5) / pixel;
    vec2 line = (1. - smoothstep(vec2(0.), vec2(width), dist))
              * (1. - smoothstep(vec2(0.12), vec2(0.45), pixel));
    return max(line.x, line.y);
  }
  void main() {
    float altitude = abs(cameraPosition.y - level);
    vec2 back = vec2(viewMatrix[0][2], viewMatrix[2][2]);
    vec2 center = cameraPosition.xz - back * altitude / max(0.45, viewMatrix[1][2]);
    float range = max(3., altitude * 1.25);
    float fade = 1. - smoothstep(range * 0.32, range, distance(floorXZ, center));
    float strength = max(0.095 * grid(floorXZ * 4., 0.8), 0.26 * grid(floorXZ, 1.1));
    gl_FragColor = vec4(ink, strength * fade);
    #include <colorspace_fragment>
  }
`;

/** A world-anchored 25 cm grid with metre divisions. */
export function FloorGrid({ level }: { level: number }) {
  const { grid } = useSceneColors();
  const uniforms = useMemo(
    () => ({ ink: { value: new Color(grid) }, level: { value: level } }),
    [grid, level],
  );
  return (
    <mesh
      position-y={level + 0.001}
      rotation-x={-Math.PI / 2}
      frustumCulled={false}
      renderOrder={-3}
    >
      <planeGeometry args={[500, 500]} />
      <shaderMaterial
        uniforms={uniforms}
        vertexShader={vertexShader}
        fragmentShader={fragmentShader}
        transparent
        depthWrite={false}
      />
    </mesh>
  );
}
