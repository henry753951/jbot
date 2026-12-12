import { Euler } from "three";
import type { Quaternion, Vector3 } from "three";

import { SurfaceKind } from "../../gen/proto/jbot/v1/spatial_pb";

const SURFACE_NAMES: Record<SurfaceKind, string> = {
  [SurfaceKind.UNSPECIFIED]: "Wall",
  [SurfaceKind.WALL]: "Wall",
  [SurfaceKind.DOOR]: "Door",
  [SurfaceKind.WINDOW]: "Window",
  [SurfaceKind.OPENING]: "Opening",
  [SurfaceKind.FLOOR]: "Floor",
};

/** Metres to at most two decimals without trailing zeros: 1.2, 0.75, 2. */
export function formatMetres(metres: number): string {
  return String(Math.round(metres * 100) / 100);
}

function sentenceCase(category: string): string {
  const words = category.replaceAll("_", " ").trim();
  return words === "" ? "Object" : words.charAt(0).toUpperCase() + words.slice(1);
}

/** An object's box as width × depth × height, from its size along local x, z and y. */
export function objectLabel(category: string, size: { x: number; y: number; z: number }): string {
  const dimensions = [size.x, size.z, size.y].map(formatMetres).join(" × ");
  return `${sentenceCase(category)} · ${dimensions} m`;
}

/** Walls and openings by width, the dimension that matters to a robot on the floor. */
export function surfaceLabel(kind: SurfaceKind, width: number): string {
  return `${SURFACE_NAMES[kind]} · ${formatMetres(width)} m`;
}

/** `fovRadians` is the long-side field of view. */
export function cameraLabel(fovRadians: number, isDefault: boolean): string {
  const degrees = Math.round((fovRadians * 180) / Math.PI);
  return `Phone camera · FOV ${String(degrees)}°${isDefault ? " (default)" : ""}`;
}

const euler = new Euler();

function degrees(radians: number): string {
  return `${String(Math.round((radians * 180) / Math.PI) || 0)}°`;
}

/**
 * Where a camera is and how it is turned: room metres, then yaw about +Y,
 * pitch about the camera's X and roll about its view axis (Euler order YXZ,
 * ARKit's camera frame). Zero yaw looks along -Z; positive pitch looks up.
 */
export function cameraPoseLabel(position: Vector3, quaternion: Quaternion): string {
  const { x, y, z } = position;
  euler.setFromQuaternion(quaternion, "YXZ");
  const place = [x, y, z].map((value) => (Math.round(value * 100) / 100).toFixed(2));
  return `x ${place[0] ?? ""}, y ${place[1] ?? ""}, z ${place[2] ?? ""} m · yaw ${degrees(euler.y)}, pitch ${degrees(euler.x)}, roll ${degrees(euler.z)}`;
}
