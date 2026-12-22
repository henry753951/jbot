import { useMemo } from "react";
import { useTheme } from "@astryxdesign/core/theme";

import { SurfaceKind } from "../gen/proto/jbot/v1/spatial_pb";

/** Opaque theme tokens only, resolved for WebGL, which cannot read CSS variables. */
export function useSceneColors() {
  const { token, mode } = useTheme();
  return useMemo(() => {
    const dark = mode === "dark";
    return {
      background: token("--color-background-muted"),
      grid: token("--color-data-neutral"),
      floor: token(dark ? "--color-data-gray-5" : "--color-background-surface"),
      wall: token(dark ? "--color-data-gray-4" : "--color-data-gray-1"),
      edge: token(dark ? "--color-data-gray-2" : "--color-data-gray-4"),
      door: token("--color-data-categorical-orange"),
      window: token("--color-data-categorical-cyan"),
      opening: token("--color-data-categorical-green"),
      route: token("--color-data-categorical-blue"),
      conflict: token("--color-error"),
      marker: token(dark ? "--color-data-blue-2" : "--color-data-blue-4"),
      limited: token("--color-data-orange-3"),
      searching: token("--color-data-purple-3"),
      rubber: token("--color-data-gray-5"),
      shell: token("--color-data-gray-1"),
      shadow: token(dark ? "--color-background-muted" : "--color-data-gray-5"),
      highlight: token("--color-text-primary"),
      objects: {
        seating: token("--color-data-categorical-teal"),
        tables: token("--color-data-categorical-brown"),
        storage: token("--color-data-categorical-indigo"),
        beds: token("--color-data-categorical-purple"),
        fixtures: token("--color-data-categorical-cyan"),
        other: token("--color-data-neutral"),
      },
    };
  }, [token, mode]);
}

export type SceneColors = ReturnType<typeof useSceneColors>;

export function objectGroup(category: string): keyof SceneColors["objects"] {
  switch (category) {
    case "sofa":
    case "chair":
      return "seating";
    case "table":
      return "tables";
    case "storage":
      return "storage";
    case "bed":
      return "beds";
    case "sink":
    case "bathtub":
    case "toilet":
    case "oven":
    case "stove":
    case "refrigerator":
    case "washer_dryer":
    case "dishwasher":
      return "fixtures";
    default:
      return "other";
  }
}

export const SURFACE_COLOR = {
  [SurfaceKind.UNSPECIFIED]: "wall",
  [SurfaceKind.WALL]: "wall",
  [SurfaceKind.DOOR]: "door",
  [SurfaceKind.WINDOW]: "window",
  [SurfaceKind.OPENING]: "opening",
  [SurfaceKind.FLOOR]: "floor",
} as const satisfies Record<SurfaceKind, keyof SceneColors>;
