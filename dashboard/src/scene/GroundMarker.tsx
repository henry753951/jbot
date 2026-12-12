import { memo, useMemo, useRef } from "react";
import { useFrame } from "@react-three/fiber";
import type { Group } from "three";
import { Color, Shape } from "three";

import { useSceneColors } from "./useSceneColors";

const pointer = new Shape();
pointer.moveTo(0, 0.32);
pointer.lineTo(-0.096, 0.175);
pointer.lineTo(0, 0.213);
pointer.lineTo(0.096, 0.175);
pointer.closePath();

const vertex = `
  varying vec2 p;
  void main() {
    p = position.xy;
    gl_Position = projectionMatrix * modelViewMatrix * vec4(position,1.);
  }
`;

const fragment = `
  varying vec2 p;
  uniform vec3 accent;
  uniform vec3 shadow;
  uniform bool uncertain;
  void main() {
    float r = length(p);
    float aa = max(0.002, fwidth(r) * 0.7);
    float rim = 1. - smoothstep(0.009 - aa, 0.009 + aa, abs(r - 0.165));
    if (uncertain) rim += 0.55 * (1. - smoothstep(0.005 - aa, 0.005 + aa, abs(r - 0.204)));
    float contact = 1. - smoothstep(0.065, 0.145, r);
    float fill = 0.14 * (1. - smoothstep(0.12, 0.18, r));
    gl_FragColor = vec4(mix(accent,shadow,contact), max(0.85 * rim, fill + contact * 0.25));
    #include <colorspace_fragment>
  }
`;

interface GroundMarkerProps {
  accent: string;
  limited: boolean;
  searching: boolean;
  /** The flat heading arrow, for the plan view; in perspective the camera glyph shows heading. */
  showHeading: boolean;
}

export const GroundMarker = memo(function GroundMarker({
  accent,
  limited,
  searching,
  showHeading,
}: GroundMarkerProps) {
  const { shadow } = useSceneColors();
  const marker = useRef<Group>(null);
  useFrame(({ camera, size }) => {
    const group = marker.current;
    if (!group?.parent) return;
    // Keep the heading legible at room scale without enlarging the physical model.
    const metresPerPixel =
      (2 * camera.position.distanceTo(group.parent.position)) /
      (camera.projectionMatrix.elements[5] * size.height);
    group.scale.setScalar(Math.max(1, metresPerPixel * 64));
  });
  const uniforms = useMemo(
    () => ({
      accent: { value: new Color(accent) },
      shadow: { value: new Color(shadow) },
      uncertain: { value: limited || searching },
    }),
    [accent, shadow, limited, searching],
  );
  return (
    <group ref={marker} rotation-x={-Math.PI / 2} position-y={0.008}>
      {/* Drawn over everything so the robot stays findable under a table or behind a wall. */}
      <mesh renderOrder={2}>
        <planeGeometry args={[0.5, 0.5]} />
        <shaderMaterial
          vertexShader={vertex}
          fragmentShader={fragment}
          uniforms={uniforms}
          transparent
          depthTest={false}
          depthWrite={false}
        />
      </mesh>
      {showHeading && !searching && (
        <mesh renderOrder={3}>
          <shapeGeometry args={[pointer]} />
          <meshBasicMaterial
            color={accent}
            transparent
            depthTest={false}
            depthWrite={false}
            toneMapped={false}
          />
        </mesh>
      )}
    </group>
  );
});
