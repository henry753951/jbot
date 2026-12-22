import { create } from "@bufbuild/protobuf";
import { describe, expect, it } from "vitest";
import { DetectionsSchema, DetectionSchema } from "../../gen/proto/jbot/v1/perception_pb";
import { PhonePoseSchema, TrackingState } from "../../gen/proto/jbot/v1/spatial_pb";
import { unixMsToNs } from "../../sync";
import { SightingHistory } from "./useSightings";

const now = 100_000;

function pose(time = now, roomId = "A", tracking = TrackingState.TRACKING) {
  return create(PhonePoseSchema, {
    roomId,
    tracking,
    capturedAtUnixNs: unixMsToNs(time),
    pose: { position: { x: 1, z: -2 } },
  });
}

function cup(x: number, trackId = 0n) {
  return create(DetectionSchema, { label: "cup", confidence: 0.9, position: { x, z: 3 }, trackId });
}

function frame(time = now, detections = [cup(1)], roomId = "A") {
  return create(DetectionsSchema, { roomId, capturedAtUnixNs: unixMsToNs(time), detections });
}

describe("located sightings", () => {
  it("requires fresh tracking and located results for the selected room", () => {
    const history = new SightingHistory("A");
    history.observe(frame(), now);
    history.pose(pose(now - 1200));
    history.observe(frame(), now);
    history.pose(pose(now, "B"));
    history.observe(frame(), now);
    history.pose(pose(now, "A", TrackingState.LIMITED));
    history.observe(frame(), now);
    expect(history.snapshot(now).phone).toBeUndefined();
    history.pose(pose());
    history.observe(frame(now, [cup(1)], "B"), now);
    history.observe(frame(now - 2100), now);
    history.observe(frame(now + 1000), now);
    history.observe(frame(now, [create(DetectionSchema, { label: "cup" }), cup(NaN)]), now);
    expect(history.snapshot(now)).toMatchObject({ phone: { x: 1, z: -2 }, sightings: [] });
    history.observe(frame(), now);
    expect(history.snapshot(now).sightings).toHaveLength(1);
    expect(history.snapshot(now + 1100).phone).toBeUndefined();
    expect(history.snapshot(now + 1100).sightings).toHaveLength(1);
    history.pose(pose(now + 1200, "B"));
    expect(history.snapshot(now + 1200).sightings).toEqual([]);
  });
  it("updates moving tracks and matches each untracked neighbour only once", () => {
    const history = new SightingHistory("A");
    history.pose(pose());
    history.observe(frame(now, [cup(2, 7n), cup(1)]), now);
    const keys = history.snapshot(now).sightings.map((s) => s.key);
    history.observe(frame(now + 100, [cup(4, 7n), cup(1.1), cup(1.2), cup(2.5)]), now + 100);
    history.observe(frame(now + 50, [cup(3, 7n)]), now + 120);
    const latest = history.snapshot(now + 120).sightings;
    expect(latest).toHaveLength(4);
    expect(latest[0]).toMatchObject({ key: keys[0], x: 4, atMs: now + 100 });
    expect(latest[1]).toMatchObject({ key: keys[1], x: 1.1 });
    expect(new Set(latest.map((s) => s.key)).size).toBe(4);
  });
  it("bounds history and expires observations from capture, even without messages", () => {
    const history = new SightingHistory("A");
    history.pose(pose());
    history.observe(
      frame(
        now - 100,
        Array.from({ length: 110 }, (_, i) => cup(i)),
      ),
      now,
    );
    history.observe(frame(now, [cup(-1)]), now);
    expect(history.snapshot(now).sightings).toHaveLength(100);
    expect(history.snapshot(now + 59_900).sightings).toHaveLength(1);
    expect(history.snapshot(now + 60_000).sightings).toEqual([]);
  });
});
