import { useMemo } from "react";
import { Color, PlaneGeometry, Vector3 } from "three";
import { RoundedBoxGeometry } from "three/addons/geometries/RoundedBoxGeometry.js";

import { SurfaceKind } from "../gen/proto/jbot/v1/spatial_pb";
import type { RoomObject, RoomSurface } from "../gen/proto/jbot/v1/spatial_pb";
import { buildWalls, placement } from "./roomGeometry";
import type { Wall } from "./roomGeometry";
import { batch, paint, useGeometry } from "./solids";
import { objectGroup, useSceneColors } from "./useSceneColors";
import { WallSection } from "./Walls";

interface RoomLayoutProps {
  surfaces: readonly RoomSurface[];
  objects: readonly RoomObject[];
  level: number;
}

function Furniture({ objects }: Pick<RoomLayoutProps, "objects">) {
  const colors = useSceneColors();
  const geometry = useGeometry(
    useMemo(() => {
      const parts = [];
      for (const object of objects) {
        const { x, y, z } = object.size ?? { x: 0, y: 0, z: 0 };
        if (!(x > 0 && y > 0 && z > 0)) continue;
        const { position, quaternion } = placement(object);
        const tint = new Color(colors.objects[objectGroup(object.category)]).lerp(
          new Color(colors.wall),
          0.36,
        );
        // Bake the contact shading in local space so it costs no extra render pass.
        const body = paint(new RoundedBoxGeometry(x, y, z, 1, 0.045), tint);
        const vertices = body.getAttribute("position");
        const color = body.getAttribute("color");
        for (let i = 0; i < vertices.count; i++) {
          const light = 0.8 + (0.4 * vertices.getY(i)) / y;
          color.setXYZ(i, tint.r * light, tint.g * light, tint.b * light);
        }
        parts.push(body.applyQuaternion(quaternion).translate(...position.toArray()));
      }
      return batch(parts);
    }, [objects, colors]),
  );
  return (
    geometry && (
      <mesh geometry={geometry}>
        <meshStandardMaterial vertexColors roughness={0.86} />
      </mesh>
    )
  );
}

// One pass of soft footprint shadows, without a shadow map or a blur target.
function Contacts({
  walls,
  objects,
  level,
}: Pick<RoomLayoutProps, "objects" | "level"> & { walls: Wall[] }) {
  const { shadow } = useSceneColors();
  const geometry = useGeometry(
    useMemo(() => {
      const planes: PlaneGeometry[] = [];
      function footprint(position: Vector3, axis: Vector3, width: number, depth: number) {
        planes.push(
          new PlaneGeometry(width + 0.26, depth + 0.26)
            .rotateX(-Math.PI / 2)
            .rotateY(Math.atan2(-axis.z, axis.x))
            .translate(position.x, level + 0.003, position.z),
        );
      }
      for (const wall of walls) {
        const axis = new Vector3(1, 0, 0).applyQuaternion(wall.quaternion);
        for (const panel of wall.panels) {
          if (panel.bottom === 0)
            footprint(
              wall.position.clone().addScaledVector(axis, (panel.left + panel.right) / 2),
              axis,
              panel.right - panel.left,
              0.1,
            );
        }
      }
      for (const object of objects) {
        if (!object.size) continue;
        const { position, quaternion } = placement(object);
        if (position.y - object.size.y / 2 > level + 0.25) continue;
        footprint(
          position,
          new Vector3(1, 0, 0).applyQuaternion(quaternion),
          object.size.x,
          object.size.z,
        );
      }
      return batch(planes);
    }, [walls, objects, level]),
  );
  const uniforms = useMemo(() => ({ ink: { value: new Color(shadow) } }), [shadow]);
  return (
    geometry && (
      <mesh geometry={geometry} renderOrder={-2}>
        <shaderMaterial
          transparent
          depthWrite={false}
          uniforms={uniforms}
          vertexShader={`varying vec2 vUv;
          void main(){vUv = uv; gl_Position = projectionMatrix * modelViewMatrix * vec4(position,1.);}`}
          fragmentShader={`varying vec2 vUv;
          uniform vec3 ink;
          void main(){
            vec2 fade = smoothstep(vec2(0.),vec2(0.23),min(vUv,1.-vUv));
            gl_FragColor = vec4(ink, 0.25 * fade.x * fade.y);
            #include <colorspace_fragment>
          }`}
        />
      </mesh>
    )
  );
}

export function RoomLayout({ surfaces, objects, level }: RoomLayoutProps) {
  const { floor } = useSceneColors();
  const walls = useMemo(() => buildWalls(surfaces), [surfaces]);
  return (
    <group>
      {surfaces.map((surface, index) => {
        if (surface.kind !== SurfaceKind.FLOOR || !surface.size) return null;
        const { position, quaternion } = placement(surface);
        return (
          <mesh key={index} position={position.setY(level - 0.035)} quaternion={quaternion}>
            <boxGeometry args={[surface.size.x, surface.size.y, 0.07]} />
            {/* Pushed back in depth so the grid, shadows and markers drawn just above it always win. */}
            <meshBasicMaterial
              color={floor}
              toneMapped={false}
              polygonOffset
              polygonOffsetFactor={1}
              polygonOffsetUnits={4}
            />
          </mesh>
        );
      })}
      {walls.map((wall, index) => (
        <WallSection key={index} wall={wall} />
      ))}
      <Contacts walls={walls} objects={objects} level={level} />
      <Furniture objects={objects} />
    </group>
  );
}
