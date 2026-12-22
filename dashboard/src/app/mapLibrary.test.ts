import { create } from "@bufbuild/protobuf";
import { describe, it, expect } from "vitest";
import { RoomMapSchema, RoomLabelsSchema } from "../gen/proto/jbot/v1/spatial_pb";
import { mapLibrary, revision, updateAnnotations } from "./mapLibrary";

const a = create(RoomMapSchema, { id: "a", name: "Room", scannedAtUnixNs: 1n });
const b = create(RoomMapSchema, { id: "b", name: "Office", scannedAtUnixNs: 1n });
const old = create(RoomLabelsSchema, { roomId: "a", scannedAtUnixNs: 1n, title: "Desk" });
describe("map library", () => {
  it("keeps presentation choice separate from phone localization", () => {
    const { room, current, name } = mapLibrary([a, b], a, [old], revision(b));
    expect(current).toBe(a);
    expect(room).toBe(b);
    expect(name(a)).toBe("Desk");
    expect(name(b)).toBe("Office");
  });
  it("never resurrects a deleted map from a stale active topic", () => {
    expect(mapLibrary([], a, []).room).toBeUndefined();
    expect(mapLibrary(undefined, a, []).room).toBe(a);
    expect(mapLibrary([b], a, [], revision(a)).current).toBeUndefined();
  });
  it("isolates scan revisions while saving and clearing overrides", () => {
    const rescan = create(RoomMapSchema, { id: "a", scannedAtUnixNs: 2n });
    expect(mapLibrary([rescan], a, [old]).saved).toBeUndefined();
    const updated = updateAnnotations([old], rescan, [], "Lab");
    expect(updated.rooms).toHaveLength(2);
    expect(updated.rooms[0]).toBe(old);
    expect(updateAnnotations([old], a, [], "").rooms).toEqual([]);
  });
});
