import { create } from "@bufbuild/protobuf";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { CameraFrameSchema, ImageEncoding } from "../../gen/proto/jbot/v1/perception_pb";
import { CameraPicture, RECENT_PICTURES } from "./cameraPicture";

interface FakeBitmap {
  width: number;
  height: number;
  isClosed: boolean;
  close(): void;
}

/** A decoder whose decodes finish when the test says, recording what it was asked for. */
function controlledDecoder() {
  const requests: { frameId: number; finish: () => void; fail: () => void }[] = [];
  const bitmaps: FakeBitmap[] = [];
  const decode = vi.fn((data: Uint8Array) => {
    const frameId = data[0] ?? 0;
    return new Promise<ImageBitmap>((resolve, reject) => {
      requests.push({
        frameId,
        finish: () => {
          const bitmap: FakeBitmap = {
            width: 480,
            height: 640,
            isClosed: false,
            close() {
              this.isClosed = true;
            },
          };
          bitmaps.push(bitmap);
          resolve(bitmap);
        },
        fail: () => reject(new DOMException("The source image could not be decoded.")),
      });
    });
  });
  return { decode, requests, bitmaps };
}

function frame(id: number, encoding = ImageEncoding.JPEG) {
  return create(CameraFrameSchema, {
    frameId: BigInt(id),
    encoding,
    width: 480,
    height: 640,
    data: new Uint8Array([id]),
  });
}

describe("camera picture", () => {
  let clock = 0;
  beforeEach(() => {
    vi.useFakeTimers();
    clock = 1_000;
  });
  afterEach(() => vi.useRealTimers());

  async function settle(advanceMs = 0) {
    clock += advanceMs;
    await vi.advanceTimersByTimeAsync(advanceMs);
  }

  function setUp() {
    const decoder = controlledDecoder();
    const picture = new CameraPicture({
      decode: decoder.decode,
      minIntervalMs: 66,
      expireAfterMs: 2_000,
      now: () => clock,
    });
    return { picture, ...decoder };
  }

  it("drops frames without decoding while inactive", () => {
    const { picture, decode } = setUp();
    picture.offer(frame(1));
    expect(decode).not.toHaveBeenCalled();
    expect(picture.picture).toBeUndefined();
  });

  it("decodes only the newest frame that waited for a decode in flight", async () => {
    const { picture, requests } = setUp();
    picture.setActive(true);
    picture.offer(frame(1));
    picture.offer(frame(2));
    picture.offer(frame(3));
    expect(requests.map((request) => request.frameId)).toEqual([1]);
    await settle(100);
    requests[0]?.finish();
    await settle();
    expect(picture.picture?.frameId).toBe(1n);
    expect(requests.map((request) => request.frameId)).toEqual([1, 3]);
  });

  it("starts at most one decode per interval", async () => {
    const { picture, requests } = setUp();
    picture.setActive(true);
    picture.offer(frame(1));
    requests[0]?.finish();
    await settle(10);
    picture.offer(frame(2));
    expect(requests).toHaveLength(1);
    await settle(56);
    expect(requests.map((request) => request.frameId)).toEqual([1, 2]);
  });

  it("keeps the recent pictures and closes each bitmap after it leaves them", async () => {
    const { picture, requests, bitmaps } = setUp();
    picture.setActive(true);
    const recentOpenWhenNotified: boolean[] = [];
    const isOpen = (held: ImageBitmap) =>
      bitmaps.some((bitmap) => bitmap === held && !bitmap.isClosed);
    picture.subscribe(() =>
      recentOpenWhenNotified.push(picture.recent.every(({ bitmap }) => isOpen(bitmap))),
    );
    for (let id = 1; id <= RECENT_PICTURES + 2; id++) {
      picture.offer(frame(id));
      requests.at(-1)?.finish();
      await settle(100);
    }
    expect(picture.recent.map(({ frameId }) => Number(frameId))).toEqual([3, 4, 5, 6]);
    expect(bitmaps.map((bitmap) => bitmap.isClosed)).toEqual([
      true,
      true,
      false,
      false,
      false,
      false,
    ]);
    expect(recentOpenWhenNotified.every(Boolean)).toBe(true);
  });

  it("releases the picture when deactivated and discards a decode that finishes later", async () => {
    const { picture, requests, bitmaps } = setUp();
    picture.setActive(true);
    picture.offer(frame(1));
    requests[0]?.finish();
    await settle(100);
    picture.offer(frame(2));
    picture.setActive(false);
    expect(picture.picture).toBeUndefined();
    requests[1]?.finish();
    await settle();
    expect(picture.picture).toBeUndefined();
    expect(bitmaps.every((bitmap) => bitmap.isClosed)).toBe(true);
  });

  it("drops a picture no newer frame followed", async () => {
    const { picture, requests, bitmaps } = setUp();
    picture.setActive(true);
    picture.offer(frame(1));
    requests[0]?.finish();
    await settle(1_999);
    expect(picture.picture).toBeDefined();
    await settle(1);
    expect(picture.picture).toBeUndefined();
    expect(bitmaps[0]?.isClosed).toBe(true);
  });

  it("names HEIC the browser cannot decode, skips further HEIC, and recovers on JPEG", async () => {
    const { picture, requests } = setUp();
    picture.setActive(true);
    picture.offer(frame(1, ImageEncoding.HEIC));
    requests[0]?.fail();
    await settle(100);
    expect(picture.problem).toBe("heic-unsupported");
    picture.offer(frame(2, ImageEncoding.HEIC));
    expect(requests).toHaveLength(1);
    picture.offer(frame(3));
    requests[1]?.finish();
    await settle();
    expect(picture.problem).toBeUndefined();
    expect(picture.picture?.frameId).toBe(3n);
  });
});
