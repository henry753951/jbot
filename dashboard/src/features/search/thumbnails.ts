import {
  ImageEncoding,
  InferenceBackend,
  type BoundingBox,
  type CameraFrame,
  type Detections,
} from "../../gen/proto/jbot/v1/perception_pb";
import { unixNsToMs, type HubClock } from "../../sync";
import type { Sighting } from "./useSightings";

const maxBytes = 4 * 1024 * 1024;
const lifetime = 2000;

export function cropRect(box: BoundingBox, image: { width: number; height: number }) {
  const x = Math.max(0, box.x) * image.width;
  const y = Math.max(0, box.y) * image.height;
  const w = Math.min(1, box.x + box.width) * image.width - x;
  const h = Math.min(1, box.y + box.height) * image.height - y;
  if (!(w >= 1 && h >= 1)) return;
  const scale = Math.min(1, 128 / Math.max(w, h));
  return {
    x,
    y,
    w,
    h,
    width: Math.max(1, Math.round(w * scale)),
    height: Math.max(1, Math.round(h * scale)),
  };
}

function thumbnail(bitmap: ImageBitmap, box: BoundingBox) {
  const rect = cropRect(box, bitmap);
  if (!rect) return;
  const canvas = document.createElement("canvas");
  canvas.width = rect.width;
  canvas.height = rect.height;
  const context = canvas.getContext("2d");
  if (!context) return;
  context.drawImage(bitmap, rect.x, rect.y, rect.w, rect.h, 0, 0, rect.width, rect.height);
  return canvas.toDataURL("image/jpeg", 0.78);
}

interface Request {
  frame: Detections;
  targets: Map<Sighting, BoundingBox>;
  clock: HubClock;
}

/** One decode at a time. A newer detection supersedes even an in-flight request. */
export class ThumbnailIndex {
  #frames: CameraFrame[] = [];
  #pending?: Request;
  #busy = false;
  // A track can recur. Only the exact observation, never its key, owns its photo.
  #photos = new WeakMap<Sighting, Sighting>();

  clear() {
    this.#frames = [];
    this.#pending = undefined;
    this.#photos = new WeakMap();
  }

  expire(now: number) {
    this.#frames = this.#frames.filter((f) => now - unixNsToMs(f.capturedAtUnixNs) <= lifetime);
    if (this.#pending && now - unixNsToMs(this.#pending.frame.capturedAtUnixNs) > lifetime)
      this.#pending = undefined;
  }

  offer(frame: CameraFrame, now: number) {
    const age = now - unixNsToMs(frame.capturedAtUnixNs);
    if (!frame.data.length || frame.data.length > maxBytes || age < -200 || age > lifetime) return;
    this.expire(now);
    this.#frames.push(frame);
    let bytes = this.#frames.reduce((sum, f) => sum + f.data.length, 0);
    while (this.#frames.length > 24 || bytes > maxBytes)
      bytes -= this.#frames.shift()?.data.length ?? 0;
    this.#pump();
  }

  request(frame: Detections, targets: Map<Sighting, BoundingBox>, clock: HubClock) {
    this.#pending =
      frame.backend === InferenceBackend.REMOTE && targets.size
        ? { frame, targets, clock }
        : undefined;
    this.#pump();
  }

  decorate(sightings: readonly Sighting[]) {
    return sightings.map((s) => this.#photos.get(s) ?? s);
  }

  #pump() {
    const request = this.#pending;
    if (!request || this.#busy) return;
    this.expire(request.clock.now());
    if (!this.#pending) return;
    const frame = this.#frames.find(
      (f) =>
        f.frameId === request.frame.frameId &&
        f.capturedAtUnixNs === request.frame.capturedAtUnixNs,
    );
    if (!frame) return;
    this.#busy = true;
    void this.#decode(frame, request);
  }

  async #decode(frame: CameraFrame, request: Request) {
    let bitmap: ImageBitmap | undefined;
    try {
      const type = frame.encoding === ImageEncoding.HEIC ? "image/heic" : "image/jpeg";
      bitmap = await createImageBitmap(new Blob([frame.data as Uint8Array<ArrayBuffer>], { type }));
      this.expire(request.clock.now());
      if (
        this.#pending !== request ||
        bitmap.width !== frame.width ||
        bitmap.height !== frame.height
      )
        return;
      for (const [sighting, box] of request.targets) {
        const photo = thumbnail(bitmap, box);
        if (photo) this.#photos.set(sighting, { ...sighting, photo });
      }
    } catch {
      // Unsupported HEIC or an unreadable frame leaves the observation text-only.
    } finally {
      bitmap?.close();
      if (this.#pending === request) this.#pending = undefined;
      this.#busy = false;
      this.#pump();
    }
  }
}
