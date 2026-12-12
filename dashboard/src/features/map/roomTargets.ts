import { Vector3 } from "three";
import type { Object3D } from "three";

import { SurfaceKind } from "../../gen/proto/jbot/v1/spatial_pb";
import type { RoomMap } from "../../gen/proto/jbot/v1/spatial_pb";
import type { OrientedBox, PickTarget } from "../../scene/picking";
import { buildWalls, placement, wallScale } from "../../scene/roomGeometry";
import type { Wall } from "../../scene/roomGeometry";
import { WALL_DEPTH } from "../../scene/Walls";
import { objectLabel, surfaceLabel } from "./sceneLabels";

// Openings stand a little proud of their wall so a ray through one names it, not the wall.
const OPENING_DEPTH = WALL_DEPTH + 0.04;

function fixed(label: string, place: (box: OrientedBox) => void): PickTarget {
  return {
    label: () => label,
    place: (box) => {
      place(box);
      return true;
    },
  };
}

/** Walls follow the cutaway: a lowered wall is picked at the height it is drawn. */
function wallTargets(wall: Wall): PickTarget[] {
  const center = new Vector3();
  const half = new Vector3();
  function place(
    box: OrientedBox,
    scale: number,
    left: number,
    right: number,
    bottom: number,
    top: number,
    depth: number,
  ) {
    center.set((left + right) / 2, ((bottom + top) / 2) * scale, 0);
    center.applyQuaternion(wall.quaternion).add(wall.position);
    half.set((right - left) / 2, ((top - bottom) / 2) * scale, depth / 2);
    box.set(center, wall.quaternion, half);
  }
  const targets: PickTarget[] = wall.apertures.map((aperture) => ({
    label: () => surfaceLabel(aperture.kind, aperture.right - aperture.left),
    place: (box, view) => {
      const { left, right, bottom, top } = aperture;
      place(box, wallScale(wall, view.camera, view.focus), left, right, bottom, top, OPENING_DEPTH);
      return true;
    },
  }));
  if (wall.panels.length > 0) {
    targets.push({
      label: () => surfaceLabel(SurfaceKind.WALL, wall.width),
      place: (box, view) => {
        const halfWidth = wall.width / 2;
        place(
          box,
          wallScale(wall, view.camera, view.focus),
          -halfWidth,
          halfWidth,
          0,
          wall.height,
          WALL_DEPTH,
        );
        return true;
      },
    });
  }
  return targets;
}

/** Everything in a scanned room that has a name and a size, objects first. */
export function roomTargets(map: RoomMap): PickTarget[] {
  const objects = map.objects.flatMap((object) => {
    const size = object.size;
    if (!size || !(size.x > 0 && size.y > 0 && size.z > 0)) return [];
    const { position, quaternion } = placement(object);
    const half = new Vector3(size.x, size.y, size.z).multiplyScalar(0.5);
    return [
      fixed(objectLabel(object.category, size), (box) => box.set(position, quaternion, half)),
    ];
  });
  return [...objects, ...buildWalls(map.surfaces).flatMap(wallTargets)];
}

/** A target that follows a moving object, for the robot and the phone camera. */
export function followTarget(
  label: () => string,
  object: () => Object3D | null,
  offset: Vector3,
  half: Vector3,
): PickTarget {
  const center = new Vector3();
  return {
    label,
    place: (box) => {
      const current = object();
      if (!current?.visible) return false;
      center.copy(offset).applyQuaternion(current.quaternion).add(current.position);
      box.set(center, current.quaternion, half);
      return true;
    },
  };
}
