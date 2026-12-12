import { Box3, Quaternion, Ray, Vector3 } from "three";

/** A box in room coordinates: centre, rotation, and half its size along each local axis. */
export class OrientedBox {
  readonly center = new Vector3();
  readonly quaternion = new Quaternion();
  readonly half = new Vector3();

  set(center: Vector3, quaternion: Quaternion, half: Vector3): this {
    this.center.copy(center);
    this.quaternion.copy(quaternion);
    this.half.copy(half);
    return this;
  }

  /** Half the height of the box's room-axis-aligned bounds. */
  halfHeight(): number {
    const { x, y, z, w } = this.quaternion;
    // Row Y of the rotation matrix gives each local axis's contribution to room Y.
    const xy = 2 * (x * y + w * z);
    const yy = 1 - 2 * (x * x + z * z);
    const zy = 2 * (y * z - w * x);
    return Math.abs(xy) * this.half.x + Math.abs(yy) * this.half.y + Math.abs(zy) * this.half.z;
  }
}

export interface PickView {
  camera: Vector3;
  /** Where the view is centred; walls cut away relative to it. */
  focus: Vector3;
}

/** Something in the room view that can be hovered, tapped or focused. */
export interface PickTarget {
  label(): string;
  /** Writes where the target is now; false when it is not drawn. */
  place(box: OrientedBox, view: PickView): boolean;
}

const inverse = new Quaternion();
const local = new Ray();
const bounds = new Box3();
const hit = new Vector3();

/** Distance along `ray` to where it enters `box`, or null when it misses. */
export function rayBoxDistance(ray: Ray, box: OrientedBox): number | null {
  inverse.copy(box.quaternion).invert();
  local.origin.copy(ray.origin).sub(box.center).applyQuaternion(inverse);
  local.direction.copy(ray.direction).applyQuaternion(inverse);
  bounds.min.copy(box.half).negate();
  bounds.max.copy(box.half);
  return local.intersectBox(bounds, hit) === null ? null : hit.distanceTo(local.origin);
}

const scratch = new OrientedBox();

/** Index of the nearest target `ray` hits, or -1. */
export function pickNearest(ray: Ray, targets: readonly PickTarget[], view: PickView): number {
  let nearest = -1;
  let nearestDistance = Infinity;
  targets.forEach((target, index) => {
    if (!target.place(scratch, view)) return;
    const distance = rayBoxDistance(ray, scratch);
    if (distance !== null && distance < nearestDistance) {
      nearest = index;
      nearestDistance = distance;
    }
  });
  return nearest;
}
