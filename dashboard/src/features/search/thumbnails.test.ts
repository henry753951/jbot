import { create } from "@bufbuild/protobuf";
import { afterEach, describe, expect, it, vi } from "vitest";
import {
  BoundingBoxSchema,
  CameraFrameSchema,
  DetectionsSchema,
  InferenceBackend,
} from "../../gen/proto/jbot/v1/perception_pb";
import { PhonePoseSchema, TrackingState } from "../../gen/proto/jbot/v1/spatial_pb";
import { unixMsToNs } from "../../sync";
import { cropRect, ThumbnailIndex } from "./thumbnails";
import { SightingHistory } from "./useSightings";

const now = 100_000;
const clock = { now: () => now, offsetMs: 0 };
const box = create(BoundingBoxSchema, { x: 0.25, y: 0.5, width: 0.5, height: 0.25 });
const image = { width: 640, height: 480 };
const photo = "data:image/jpeg;base64,AAAA";
function capture(time: number, frameId = 1n) {
  return create(CameraFrameSchema, {
    ...image,
    frameId,
    capturedAtUnixNs: unixMsToNs(time),
    data: new Uint8Array([1]),
  });
}

function setup() {
  const history = new SightingHistory("A");
  const index = new ThumbnailIndex();
  history.pose(
    create(PhonePoseSchema, {
      roomId: "A",
      tracking: TrackingState.TRACKING,
      capturedAtUnixNs: unixMsToNs(now),
      pose: { position: {} },
    }),
  );
  const decode = vi.fn(() => Promise.resolve({ ...image, close: vi.fn() }));
  vi.stubGlobal("createImageBitmap", decode);
  vi.stubGlobal("document", {
    createElement: () => ({ getContext: () => ({ drawImage: vi.fn() }), toDataURL: () => photo }),
  });
  function result(time: number, backend = InferenceBackend.REMOTE) {
    const frame = create(DetectionsSchema, {
      roomId: "A",
      backend,
      frameId: 1n,
      capturedAtUnixNs: unixMsToNs(time),
      detections: [{ label: "cup", trackId: 4n, confidence: 0.9, box, position: { x: 1, z: 2 } }],
    });
    const targets = history.observe(frame, now);
    if (!targets) throw new Error("Expected a sighting");
    index.request(frame, targets, clock);
  }
  return {
    index,
    decode,
    result,
    photos: () => index.decorate(history.snapshot(now).sightings).map((s) => s.photo),
  };
}
afterEach(() => vi.unstubAllGlobals());

describe("live thumbnails", () => {
  it("crops upright top-left coordinates, clips at the edge and preserves aspect ratio", () => {
    expect(cropRect(box, image)).toEqual({
      x: 160,
      y: 240,
      w: 320,
      h: 120,
      width: 128,
      height: 48,
    });
    expect(cropRect({ ...box, x: 0.875 }, image)).toMatchObject({ w: 80, width: 80, height: 120 });
    expect(cropRect({ ...box, y: 2 }, image)).toBeUndefined();
  });
  it("waits for the exact remote capture and never reuses a photo for a new observation of its track", async () => {
    const { index, result, photos, decode } = setup();
    index.offer(capture(now - 200), now);
    result(now - 200, InferenceBackend.ON_DEVICE);
    const wrong = capture(now - 100);
    wrong.capturedAtUnixNs += 1n;
    index.offer(wrong, now);
    index.offer(capture(now - 100, 2n), now);
    result(now - 100);
    expect(decode).not.toHaveBeenCalled();
    expect(photos()).toEqual([undefined]);
    index.offer(capture(now - 100), now);
    await Promise.resolve();
    expect(photos()).toEqual([photo]);
    result(now);
    expect(photos()).toEqual([undefined]);
  });
  it("drops old or oversized buffers and cancels a pending decode on session reset", async () => {
    const { index, result, photos, decode } = setup();
    const large = new Uint8Array(3 * 1024 * 1024);
    index.offer({ ...capture(now - 200), data: large }, now);
    index.offer({ ...capture(now - 100), data: large }, now);
    result(now - 200);
    expect(decode).not.toHaveBeenCalled();
    result(now - 100);
    index.clear();
    await Promise.resolve();
    expect(decode).toHaveBeenCalledTimes(1);
    expect(photos()).toEqual([undefined]);
    index.offer(capture(now), now);
    index.expire(now + 2100);
    result(now);
    expect(decode).toHaveBeenCalledTimes(1);
  });
  it("keeps one decode in flight and skips superseded detections", async () => {
    const { index, result, photos, decode } = setup();
    for (const time of [now - 200, now - 100, now]) {
      index.offer(capture(time), now);
      result(time);
    }
    expect(decode).toHaveBeenCalledTimes(1);
    await Promise.resolve();
    expect(photos()).toEqual([undefined]);
    await Promise.resolve();
    expect(decode).toHaveBeenCalledTimes(2);
    expect(photos()).toEqual([photo]);
  });
});
