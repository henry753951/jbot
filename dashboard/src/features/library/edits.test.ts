import { create, fromBinary, toBinary } from "@bufbuild/protobuf";
import { describe, expect, it } from "vitest";
import { MapLabelSchema, RoomLabelsSchema } from "../../gen/proto/jbot/v1/spatial_pb";
import { editLabel, area, sameValues, record, step } from "./edits";

describe("saved map edits", () => {
  it("moves and resizes a named zone without changing its identity", () => {
    const zone = { ...area(1, 2, 4, 3), text: "閱讀區" };
    const moved = area(5, 6, 2, 1, zone);
    expect(moved).toEqual({
      ...zone,
      center: { ...zone.center, x: 5, z: 6 },
      widthM: 2,
      depthM: 1,
    });
    expect(zone.center.x).toBe(1);
  });
  it("restores a scanned name and deletes a legacy point without changing other labels", () => {
    const sofa = create(MapLabelSchema, { key: "object:0", text: "沙發" });
    const point = create(MapLabelSchema, { key: "zone:old", text: "入口", center: { x: 1, z: 2 } });
    const labels = [sofa, point];
    const updated = editLabel(labels, sofa.key, { ...sofa, text: "長椅" });
    expect(updated.map((l) => l.text)).toEqual(["長椅", point.text]);
    expect(editLabel(updated, sofa.key)).toEqual([point]);
    expect(editLabel(updated, point.key)).toEqual([updated[0]]);
    expect(labels[0]?.text).toBe("沙發");
  });
  it("groups text entry, redoes a drawing, and drops the redo branch after a new edit", () => {
    const saved = { title: "", labels: [] };
    const drawn = { title: "", labels: [area(2, 3, 1, 1)] };
    let draft = record(undefined, saved, drawn);
    for (const title of ["書", "書房"]) draft = record(draft, saved, { ...drawn, title }, "title");
    if (!draft) throw new Error("missing draft");
    const untitled = step(draft, "undo");
    expect(untitled.values).toEqual(drawn);
    const undone = step(untitled, "undo");
    expect(undone.values).toEqual(saved);
    expect(step(step(undone, "redo"), "redo").values.title).toBe("書房");
    const revised = record(undone, saved, { ...saved, title: "客廳" });
    if (!revised) throw new Error("missing edit");
    expect(step(revised, "redo").values).toEqual({ title: "客廳", labels: [] });
  });
  it("recognizes a binary state echo and detects edits from another client", () => {
    const sent = create(RoomLabelsSchema, {
      title: "書房",
      labels: [area(1.23456, -3.67, 1.23, 4.56)],
    });
    const echo = fromBinary(RoomLabelsSchema, toBinary(RoomLabelsSchema, sent));
    expect(sameValues(sent, echo)).toBe(true);
    expect(sameValues(sent, { ...echo, title: "教室" })).toBe(false);
    expect(sameValues(sent, { ...echo, labels: [] })).toBe(false);
    expect(
      sameValues(sent, { ...echo, labels: echo.labels.map((l) => ({ ...l, text: "入口" })) }),
    ).toBe(false);
  });
});
