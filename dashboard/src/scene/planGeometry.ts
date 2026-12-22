import { Vector3 } from "three";

import { SurfaceKind, type MapLabel, type RoomMap } from "../gen/proto/jbot/v1/spatial_pb";
import { placement } from "./roomGeometry";
import { objectGroup, SURFACE_COLOR } from "./useSceneColors";

const names = new Map(
  Object.entries({
    floor: "地板",
    wall: "牆面",
    door: "門",
    window: "窗戶",
    opening: "通道",
    storage: "收納櫃",
    refrigerator: "冰箱",
    stove: "爐台",
    bed: "床",
    sink: "水槽",
    washer_dryer: "洗烘衣機",
    toilet: "馬桶",
    bathtub: "浴缸",
    oven: "烤箱",
    dishwasher: "洗碗機",
    table: "桌子",
    sofa: "沙發",
    chair: "椅子",
    fireplace: "壁爐",
    television: "電視",
    stairs: "樓梯",
    unknown: "物件",
    living_room: "客廳",
    dining_room: "餐廳",
    bedroom: "臥室",
    bathroom: "浴室",
    kitchen: "廚房",
    laundry_room: "洗衣間",
    hallway: "走廊",
    unidentified: "未分類區域",
  }),
);

interface Point {
  x: number;
  z: number;
}

export interface PlanItem extends Point {
  key: string;
  kind: (typeof SURFACE_COLOR)[SurfaceKind] | "section" | "object" | "zone";
  defaultText: string;
  text: string;
  widthM: number;
  depthM: number;
  angle: number;
  polygon?: readonly Point[];
  group?: ReturnType<typeof objectGroup>;
}

/** Keep source indices even when an incomplete scan omits a neighbouring feature's pose. */
export function planItems(room: RoomMap, labels: readonly MapLabel[] = []): PlanItem[] {
  const overrides = new Map(labels.map((label) => [label.key, label.text]));
  const items: PlanItem[] = [];
  function add(key: string, name: string, shape: Omit<PlanItem, "key" | "text" | "defaultText">) {
    const defaultText = names.get(name) ?? name;
    items.push({ ...shape, key, defaultText, text: overrides.get(key) ?? defaultText });
  }
  room.surfaces.forEach((surface, i) => {
    const kind = SURFACE_COLOR[surface.kind];
    const polygon = kind === "floor" && surface.polygon.length >= 3 ? surface.polygon : undefined;
    if (!polygon && (!surface.pose?.position || !surface.size)) return;
    const { position, quaternion } = placement(surface);
    const axis = new Vector3(1, 0, 0).applyQuaternion(quaternion);
    if (polygon && !surface.pose?.position) {
      for (const point of polygon) position.add(point);
      position.divideScalar(polygon.length);
    }
    add("surface:" + String(i), kind, {
      kind,
      x: position.x,
      z: position.z,
      angle: Math.atan2(axis.z, axis.x),
      widthM: surface.size?.x ?? 0,
      depthM: kind === "floor" ? (surface.size?.y ?? 0) : 0,
      polygon,
    });
  });
  room.objects.forEach((object, i) => {
    if (!object.pose?.position || !object.size) return;
    const { position, quaternion } = placement(object);
    const axis = new Vector3(1, 0, 0).applyQuaternion(quaternion);
    add("object:" + String(i), object.category || "unknown", {
      kind: "object",
      x: position.x,
      z: position.z,
      angle: Math.atan2(axis.z, axis.x),
      widthM: object.size.x,
      depthM: object.size.z,
      group: objectGroup(object.category),
    });
  });
  room.sections.forEach(({ label, center }, i) => {
    if (center)
      add("section:" + String(i), label || "unidentified", {
        kind: "section",
        x: center.x,
        z: center.z,
        widthM: 0,
        depthM: 0,
        angle: 0,
      });
  });
  for (const { key, center, widthM, depthM } of labels) {
    if (key.startsWith("zone:") && center)
      add(key, widthM && depthM ? "區域" : "地點", {
        kind: "zone",
        x: center.x,
        z: center.z,
        widthM,
        depthM,
        angle: 0,
      });
  }
  return items;
}

export function planBounds(items: readonly PlanItem[]) {
  let left = Infinity,
    right = -Infinity,
    top = Infinity,
    bottom = -Infinity;
  function include(x: number, z: number) {
    left = Math.min(left, x);
    right = Math.max(right, x);
    top = Math.min(top, z);
    bottom = Math.max(bottom, z);
  }
  for (const { polygon, x, z, widthM, depthM, angle } of items) {
    if (polygon) {
      for (const p of polygon) include(p.x, p.z);
      continue;
    }
    const c = Math.abs(Math.cos(angle)),
      s = Math.abs(Math.sin(angle));
    const dx = (widthM * c + depthM * s) / 2,
      dz = (widthM * s + depthM * c) / 2;
    include(x - dx, z - dz);
    include(x + dx, z + dz);
  }
  if (!items.length) {
    include(-2, -2);
    include(2, 2);
  }
  const span = Math.max(2, right - left, bottom - top);
  const pad = Math.max(0.45, span * 0.08);
  return {
    left: left - pad,
    top: top - pad,
    width: right - left + 2 * pad,
    height: bottom - top + 2 * pad,
  };
}

export function planViewBox(items: readonly PlanItem[]) {
  const { left, top, width, height } = planBounds(items);
  return [left, top, width, height].join(" ");
}
