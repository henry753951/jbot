import { create } from "@bufbuild/protobuf";
import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { describe, expect, it } from "vitest";
import { MapLabelSchema, RoomMapSchema, SurfaceKind } from "../gen/proto/jbot/v1/spatial_pb";
import { planBounds, planItems, planViewBox } from "./planGeometry";
import { SemanticPlan, dragZone } from "./SemanticPlan";

describe("room plans", () => {
  it("projects a rotated object in metres, keeping scan indices across missing poses", () => {
    const room = create(RoomMapSchema, {
      objects: [
        {},
        {
          category: "table",
          size: { x: 4, y: 0.7, z: 1 },
          pose: { position: { x: -4, z: 3 }, orientation: { y: Math.SQRT1_2, w: Math.SQRT1_2 } },
        },
      ],
    });
    const items = planItems(room, [create(MapLabelSchema, { key: "object:1", text: "工作桌" })]);
    expect(items[0]).toMatchObject({
      key: "object:1",
      defaultText: "桌子",
      text: "工作桌",
      x: -4,
      z: 3,
    });
    expect(items[0]?.angle).toBeCloseTo(-Math.PI / 2);
    expect(planBounds(items).height - planBounds(items).width).toBeCloseTo(3);
    expect(planItems(room)[0]?.text).toBe("桌子");
  });

  it("uses the world polygon directly and includes zone extents and named points", () => {
    const room = create(RoomMapSchema, {
      surfaces: [
        {
          kind: SurfaceKind.FLOOR,
          pose: { position: { x: 10, z: 10 } },
          size: { x: 50, y: 50 },
          polygon: [
            { x: 9, z: 9 },
            { x: 12, z: 9 },
            { x: 9, z: 12 },
          ],
        },
      ],
      sections: [{ label: "living_room", center: { x: 10, z: 10 } }],
    });
    const items = planItems(room, [
      create(MapLabelSchema, {
        key: "zone:a",
        text: "休息區",
        center: { x: 12, z: 12 },
        widthM: 2,
        depthM: 4,
      }),
      create(MapLabelSchema, { key: "zone:b", text: "入口", center: { x: 8, z: 10 } }),
    ]);
    expect(items[1]?.text).toBe("客廳");
    const { left, top, width, height } = planBounds(items);
    expect(left).toBeCloseTo(7.55);
    expect(top).toBeCloseTo(8.55);
    expect(width).toBeCloseTo(5.9);
    expect(height).toBeCloseTo(5.9);
    expect(planViewBox([])).not.toMatch(/NaN|Infinity/);
  });

  it("layers the door above its wall and gives a selected label priority over neighbours", () => {
    const pose = { position: { x: 0, z: 0 } };
    const room = create(RoomMapSchema, {
      surfaces: [
        { kind: SurfaceKind.DOOR, pose, size: { x: 1, y: 2 } },
        { kind: SurfaceKind.WALL, pose, size: { x: 4, y: 3 } },
      ],
      sections: [{ label: "kitchen", center: { x: 0, z: 0 } }],
    });
    const svg = renderToStaticMarkup(
      createElement(
        SemanticPlan,
        { room, labels: [], selected: "surface:0", onSelect: () => undefined },
        createElement("circle", { id: "robot", cx: 1, cy: 2, r: 0.1 }),
      ),
    );
    expect(svg).toMatch(/data-kind="wall".+data-kind="door"[^>]*aria-pressed="true"/);
    expect(svg).toContain(">門</text>");
    expect(svg).not.toContain(">廚房</text>");
    expect(svg.indexOf('id="robot"')).toBeGreaterThan(svg.indexOf("</text>"));
  });
});

describe("drawing zones in room coordinates", () => {
  const bounds = { left: -4, top: -3, width: 8, height: 6 };
  const source = { x: 1, z: 1, widthM: 2, depthM: 2 };
  it("allows a backwards drag and clips it at the map edge", () => {
    expect(dragZone({ x: 2, z: 1 }, { x: -10, z: -10 }, bounds)).toEqual({
      x: -1,
      z: -1,
      widthM: 6,
      depthM: 4,
    });
  });
  it("keeps the full rectangle on the map when moving from an off-centre grab", () => {
    expect(dragZone({ x: 1.5, z: 0 }, { x: 10, z: -10 }, bounds, source)).toEqual({
      x: 3,
      z: -2,
      widthM: 2,
      depthM: 2,
    });
  });
  it("anchors the opposite corner and stops resizing at the minimum", () => {
    const topLeft = dragZone({ x: 0, z: 0 }, { x: -2, z: -1 }, bounds, source, [-1, -1]);
    expect(topLeft).toEqual({ x: 0, z: 0.5, widthM: 4, depthM: 3 });
    const bottomRight = dragZone({ x: 2, z: 2 }, { x: -1, z: -1 }, bounds, source, [1, 1]);
    expect(bottomRight).toEqual({ x: 0.05, z: 0.05, widthM: 0.1, depthM: 0.1 });
  });
  it("adds handles only for a selected editable rectangle and suspends picking while drawing", () => {
    const props = {
      room: create(RoomMapSchema),
      labels: [
        create(MapLabelSchema, { key: "zone:a", text: "前台", center: {}, widthM: 1, depthM: 1 }),
      ],
      selected: "zone:a",
      onSelect: () => undefined,
    };
    const render = (editing: Partial<Parameters<typeof SemanticPlan>[0]>) =>
      renderToStaticMarkup(createElement(SemanticPlan, { ...props, ...editing }));
    expect(render({})).not.toContain("<circle");
    expect(render({ onUpdateZone: () => undefined }).match(/cursor:/g)).toHaveLength(4);
    const drawing = render({ onDrawZone: () => undefined, onUpdateZone: () => undefined });
    expect(drawing).not.toContain('role="button"');
    expect(drawing).not.toContain("<circle");
  });
});
