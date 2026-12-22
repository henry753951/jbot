import type { MapLabel, RoomMap, RoomLabels } from "../gen/proto/jbot/v1/spatial_pb";

export function revision(room: RoomMap) {
  return room.id + ":" + String(room.scannedAtUnixNs);
}

// A phone may replace the retained library with an empty snapshot. Only use
// the active layout as a fallback for older phones without a library.
export function mapLibrary(
  library: readonly RoomMap[] | undefined,
  active: RoomMap | undefined,
  rooms: readonly RoomLabels[],
  choice?: string,
) {
  const maps = library ?? (active?.id ? [active] : []);
  const annotations = new Map(rooms.map((r) => [r.roomId + ":" + String(r.scannedAtUnixNs), r]));
  const values = (r: RoomMap) => annotations.get(revision(r));
  const name = (r: RoomMap) => [values(r)?.title, r.name].find(Boolean) ?? "未命名地圖";
  const current = maps.find((r) => active && revision(r) === revision(active));
  const room = choice ? maps.find((r) => revision(r) === choice) : (current ?? maps[0]);
  return { maps, current, room, name, values, saved: room && values(room) };
}

export function updateAnnotations(
  rooms: readonly RoomLabels[],
  room: RoomMap,
  labels: MapLabel[],
  title: string,
) {
  const rest = rooms.filter(
    (r) => r.roomId !== room.id || r.scannedAtUnixNs !== room.scannedAtUnixNs,
  );
  return {
    rooms:
      labels.length || title
        ? [...rest, { roomId: room.id, scannedAtUnixNs: room.scannedAtUnixNs, labels, title }]
        : rest,
  };
}
