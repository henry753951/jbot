import { memo, useMemo, useRef } from "react";
import type { RefObject } from "react";
import { useFrame } from "@react-three/fiber";
import { Color, Matrix4, Vector3 } from "three";
import type { Group, InstancedMesh } from "three";

const CAPACITY = 64;
const LIFETIME = 2.8;

export const Trail = memo(function Trail({
  robot,
  color,
}: {
  robot: RefObject<Group | null>;
  color: string;
}) {
  const mesh = useRef<InstancedMesh>(null);
  const uniforms = useMemo(() => ({ ink: { value: new Color(color) } }), [color]);
  const history = useMemo(
    () => ({
      samples: Array.from({ length: CAPACITY }, () => ({ x: 0, z: 0, time: -Infinity })),
      next: 0,
      matrix: new Matrix4(),
      scale: new Vector3(),
    }),
    [],
  );
  useFrame(({ invalidate }) => {
    if (!mesh.current || !robot.current) return;
    const { samples, matrix, next, scale } = history;
    const { x, y, z } = robot.current.position;
    const now = performance.now() / 1000;
    const last = samples[(next + CAPACITY - 1) % CAPACITY];
    const sample = samples[next];
    if (!last || !sample) return;
    const distance = Math.hypot(x - last.x, z - last.z);
    if (distance > 0.6 || last.time === -Infinity) {
      for (const point of samples) point.time = -Infinity;
      last.x = x;
      last.z = z;
      last.time = now - LIFETIME;
    } else if (distance > 0.035) {
      sample.x = x;
      sample.z = z;
      sample.time = now;
      history.next = (next + 1) % CAPACITY;
    }
    let count = 0;
    for (const point of samples) {
      const life = 1 - (now - point.time) / LIFETIME;
      if (life <= 0) continue;
      matrix
        .makeRotationX(-Math.PI / 2)
        .scale(scale.setScalar(life))
        .setPosition(point.x, y + 0.006, point.z);
      mesh.current.setMatrixAt(count++, matrix);
    }
    mesh.current.count = count;
    mesh.current.instanceMatrix.needsUpdate = true;
    if (count) invalidate();
  });
  return (
    <instancedMesh ref={mesh} args={[undefined, undefined, CAPACITY]} frustumCulled={false}>
      <circleGeometry args={[0.009, 10]} />
      <shaderMaterial
        transparent
        depthWrite={false}
        uniforms={uniforms}
        vertexShader={`varying float life;
          void main() {
            life = instanceMatrix[0][0];
            gl_Position = projectionMatrix * modelViewMatrix * instanceMatrix * vec4(position,1.);
          }`}
        fragmentShader={`varying float life;
          uniform vec3 ink;
          void main() {
            gl_FragColor = vec4(ink, 0.45 * life);
            #include <colorspace_fragment>
          }`}
      />
    </instancedMesh>
  );
});
