import { create } from "@bufbuild/protobuf";
import { describe, expect, it } from "vitest";

import { BoundingBoxSchema, DetectionSchema } from "../../gen/proto/jbot/v1/perception_pb";
import {
  boxRect,
  containRect,
  detectionLabel,
  labelRect,
  pictureWithDetections,
} from "./detectionOverlay";

const box = create(BoundingBoxSchema, { x: 0.25, y: 0.5, width: 0.5, height: 0.25 });
const person = create(DetectionSchema, {
  box,
  label: "person",
  confidence: 0.874,
});

function result(frameId: number, capturedAtMs: number) {
  return { frameId: BigInt(frameId), capturedAtMs, detections: [person] };
}

describe("matching results to pictures", () => {
  const recent = [
    { frameId: 40n, capturedAtMs: 9_800 },
    { frameId: 41n, capturedAtMs: 9_900 },
    { frameId: 42n, capturedAtMs: 10_000 },
  ];

  it("shows the held picture a result was computed from, with its boxes", () => {
    expect(pictureWithDetections(recent, result(41, 9_900), 10_050)).toEqual({
      picture: recent[1],
      detections: [person],
      isExact: true,
    });
  });

  it("falls back to the newest picture when the result's frame is no longer held", () => {
    expect(pictureWithDetections(recent, result(38, 9_600), 10_050)).toEqual({
      picture: recent[2],
      detections: [person],
      isExact: false,
    });
  });

  it("hides results captured more than a second ago on the hub clock", () => {
    expect(pictureWithDetections(recent, result(42, 10_000), 11_001)).toEqual({
      picture: recent[2],
      detections: [],
      isExact: false,
    });
  });

  it("hides results a second away from the newest picture's capture", () => {
    expect(pictureWithDetections(recent, result(30, 8_900), 9_850)?.detections).toEqual([]);
  });

  it("shows the newest picture before any result, and nothing without pictures", () => {
    expect(pictureWithDetections(recent, undefined, 10_000)?.picture).toBe(recent[2]);
    expect(pictureWithDetections([], result(42, 10_000), 10_000)).toBeUndefined();
  });
});

describe("boxes on the displayed picture", () => {
  it("fills an area of the picture's shape", () => {
    expect(containRect(3 / 4, { width: 300, height: 400 })).toEqual({
      x: 0,
      y: 0,
      width: 300,
      height: 400,
    });
  });

  it("letterboxes a portrait picture in a wide area, bars at the sides", () => {
    expect(containRect(3 / 4, { width: 800, height: 400 })).toEqual({
      x: 250,
      y: 0,
      width: 300,
      height: 400,
    });
  });

  it("letterboxes a wide picture in a tall area, bars above and below", () => {
    expect(containRect(16 / 9, { width: 320, height: 400 })).toEqual({
      x: 0,
      y: 110,
      width: 320,
      height: 180,
    });
  });

  it("maps a normalised box into the letterboxed picture", () => {
    const shown = containRect(3 / 4, { width: 800, height: 400 });
    expect(boxRect(box, shown)).toEqual({
      x: 250 + 0.25 * 300,
      y: 0.5 * 400,
      width: 150,
      height: 100,
    });
  });

  it("labels a box with its class and whole-percent confidence", () => {
    expect(detectionLabel(person)).toBe("person 87%");
    expect(detectionLabel(create(DetectionSchema, { classId: 7, confidence: 0.5 }))).toBe(
      "class 7 50%",
    );
  });
});

describe("label placement", () => {
  // A portrait picture letterboxed in a landscape frame.
  const picture = { x: 100, y: 0, width: 150, height: 200 };
  const size = { width: 60, height: 16 };

  it("sits on the box's top edge", () => {
    expect(labelRect({ x: 120, y: 50, width: 40, height: 40 }, picture, size)).toEqual({
      x: 120,
      y: 34,
      ...size,
    });
  });

  it("goes inside a box that touches the top of the picture", () => {
    expect(labelRect({ x: 120, y: 4, width: 40, height: 40 }, picture, size).y).toBe(4);
  });

  it("stays inside the picture's right edge, not on the letterbox", () => {
    expect(labelRect({ x: 230, y: 50, width: 20, height: 40 }, picture, size).x).toBe(190);
  });

  it("starts at the picture's left edge when wider than the room to its right", () => {
    expect(
      labelRect({ x: 110, y: 50, width: 20, height: 40 }, picture, { ...size, width: 200 }).x,
    ).toBe(100);
  });
});
