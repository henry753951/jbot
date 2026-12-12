import { useEffect } from "react";
import { Color, BufferAttribute } from "three";
import type { BufferGeometry, ColorRepresentation } from "three";
import { mergeGeometries } from "three/addons/utils/BufferGeometryUtils.js";

/** Batch static parts with a single matte material, baking their linear colors into vertices. */
export function paint(part: BufferGeometry, tint: ColorRepresentation) {
  const color = new Color(tint);
  const count = part.getAttribute("position").count;
  const colors = new Float32Array(count * 3);
  for (let i = 0; i < count; i++) color.toArray(colors, i * 3);
  return part.setAttribute("color", new BufferAttribute(colors, 3));
}

export function batch(parts: BufferGeometry[]) {
  return parts.length ? mergeGeometries(parts) : null;
}

// Fiber owns declarative geometries, but not geometries passed as props.
export function useGeometry<T extends BufferGeometry | null>(geometry: T) {
  useEffect(() => () => geometry?.dispose(), [geometry]);
  return geometry;
}
