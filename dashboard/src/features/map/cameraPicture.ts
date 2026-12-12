import { ImageEncoding } from "../../gen/proto/jbot/v1/perception_pb";
import type { CameraFrame } from "../../gen/proto/jbot/v1/perception_pb";
import type { Pose } from "../../gen/proto/jbot/v1/common_pb";
import { unixNsToMs } from "../../sync";

/** One decoded camera frame. Its bitmap is closed once it leaves `recent`. */
export interface Picture {
  readonly bitmap: ImageBitmap;
  readonly frameId: bigint;
  /** Hub clock, Unix ms. */
  readonly capturedAtMs: number;
  /** Upright pixels, as the frame was encoded. */
  readonly width: number;
  readonly height: number;
  /** Camera pose in the room at capture; undefined when the phone was not tracking. */
  readonly cameraPose: Pose | undefined;
}

export type PictureProblem = "heic-unsupported" | "undecodable";

export type Decode = (data: Uint8Array, mimeType: string) => Promise<ImageBitmap>;

interface CameraPictureOptions {
  decode?: Decode;
  /** At most one decode starts per interval; frames in between are skipped. */
  minIntervalMs?: number;
  /** The picture is dropped when no newer frame was shown for this long. */
  expireAfterMs?: number;
  now?: () => number;
}

/** About 15 fps: above the phone's 10, so a steady stream is never thinned. */
export const MIN_DECODE_INTERVAL_MS = 66;
export const PICTURE_EXPIRY_MS = 2_000;
/**
 * Decoded pictures kept, newest last: enough to cover the usual
 * capture-to-result latency at 10 fps, so a result can be drawn on the very
 * frame it was computed from. About 1.2 MB each at 480 × 640.
 */
export const RECENT_PICTURES = 4;

const MIME_TYPES: Record<ImageEncoding, string> = {
  [ImageEncoding.UNSPECIFIED]: "image/jpeg",
  [ImageEncoding.JPEG]: "image/jpeg",
  [ImageEncoding.HEIC]: "image/heic",
};

/**
 * Records main-thread time for DevTools and `PerformanceObserver`, then drops
 * the entry from the timeline buffer, which would otherwise grow by two
 * entries a frame for as long as the page is open.
 */
export function measureSince(name: string, startMs: number): void {
  performance.measure(name, { start: startMs });
  performance.clearMeasures(name);
}

const decodeBitmap: Decode = (data, mimeType) =>
  // The browser decodes a Blob off the main thread; the Blob copies only the
  // frame's bytes out of the socket message.
  createImageBitmap(new Blob([data as Uint8Array<ArrayBuffer>], { type: mimeType }));

/**
 * The newest camera frames, each decoded once for everything that shows it
 * (the frustum's far face and the camera card). Frames arrive faster than they can
 * matter, so this never queues: while a decode is in flight only the newest
 * waiting frame is kept, starts are capped at one per `minIntervalMs`, and
 * while inactive (picture hidden, tab in the background) frames are dropped
 * on arrival without decoding and the last picture is released.
 *
 * Listeners run synchronously when the pictures or the problem change; they
 * must not keep a bitmap that is no longer in `recent`.
 */
export class CameraPicture {
  readonly #decode: Decode;
  readonly #minIntervalMs: number;
  readonly #expireAfterMs: number;
  readonly #now: () => number;
  readonly #listeners = new Set<() => void>();
  #recent: Picture[] = [];
  #problem: PictureProblem | undefined;
  #isActive = false;
  #isDecoding = false;
  #waiting: CameraFrame | undefined;
  #lastStartMs = -Infinity;
  #startTimer: ReturnType<typeof setTimeout> | undefined;
  #expiryTimer: ReturnType<typeof setTimeout> | undefined;
  // Bumped on deactivation, so a decode that finishes afterwards is discarded.
  #generation = 0;

  constructor({
    decode = decodeBitmap,
    minIntervalMs = MIN_DECODE_INTERVAL_MS,
    expireAfterMs = PICTURE_EXPIRY_MS,
    now = () => performance.now(),
  }: CameraPictureOptions = {}) {
    this.#decode = decode;
    this.#minIntervalMs = minIntervalMs;
    this.#expireAfterMs = expireAfterMs;
    this.#now = now;
  }

  /** The newest picture. */
  get picture(): Picture | undefined {
    return this.#recent.at(-1);
  }

  /** Up to `RECENT_PICTURES` pictures, oldest first. */
  get recent(): readonly Picture[] {
    return this.#recent;
  }

  /** Why the newest frames cannot be shown; cleared by the next decoded frame. */
  get problem(): PictureProblem | undefined {
    return this.#problem;
  }

  get isActive(): boolean {
    return this.#isActive;
  }

  subscribe(listener: () => void): () => void {
    this.#listeners.add(listener);
    return () => this.#listeners.delete(listener);
  }

  setActive(isActive: boolean): void {
    if (isActive === this.#isActive) return;
    this.#isActive = isActive;
    if (isActive) return;
    this.#generation += 1;
    this.#waiting = undefined;
    clearTimeout(this.#startTimer);
    this.#startTimer = undefined;
    this.#release();
  }

  /** Hands over a frame; decoded later or never, depending on what comes next. */
  offer(frame: CameraFrame): void {
    if (!this.#isActive) return;
    // A browser without HEIC fails every such frame the same way; skip them
    // until the phone sends JPEG again.
    if (frame.encoding === ImageEncoding.HEIC && this.#problem === "heic-unsupported") return;
    this.#waiting = frame;
    this.#pump();
  }

  #pump(): void {
    if (this.#isDecoding || this.#startTimer !== undefined || this.#waiting === undefined) return;
    const waitMs = this.#lastStartMs + this.#minIntervalMs - this.#now();
    if (waitMs > 0) {
      this.#startTimer = setTimeout(() => {
        this.#startTimer = undefined;
        this.#pump();
      }, waitMs);
      return;
    }
    const frame = this.#waiting;
    this.#waiting = undefined;
    void this.#show(frame);
  }

  async #show(frame: CameraFrame): Promise<void> {
    const generation = this.#generation;
    this.#isDecoding = true;
    this.#lastStartMs = this.#now();
    let bitmap: ImageBitmap | undefined;
    try {
      const requestedAt = performance.now();
      const request = this.#decode(frame.data, MIME_TYPES[frame.encoding]);
      measureSince("camera picture: decode request", requestedAt);
      bitmap = await request;
    } catch {
      // Browsers reject what they cannot decode without saying why; the
      // encoding is the one cause the dashboard can name.
      if (generation === this.#generation) {
        this.#setProblem(
          frame.encoding === ImageEncoding.HEIC ? "heic-unsupported" : "undecodable",
        );
      }
    }
    this.#isDecoding = false;
    if (generation !== this.#generation) {
      bitmap?.close();
      return;
    }
    if (bitmap !== undefined) {
      const shownAt = performance.now();
      this.#recent.push({
        bitmap,
        frameId: frame.frameId,
        capturedAtMs: unixNsToMs(frame.capturedAtUnixNs),
        width: bitmap.width,
        height: bitmap.height,
        cameraPose: frame.cameraPose,
      });
      const evicted = this.#recent.length > RECENT_PICTURES ? this.#recent.shift() : undefined;
      this.#problem = undefined;
      this.#armExpiry();
      this.#notify();
      evicted?.bitmap.close();
      measureSince("camera picture: show", shownAt);
    }
    this.#pump();
  }

  #armExpiry(): void {
    clearTimeout(this.#expiryTimer);
    this.#expiryTimer = setTimeout(() => {
      this.#expiryTimer = undefined;
      this.#release();
    }, this.#expireAfterMs);
  }

  #release(): void {
    clearTimeout(this.#expiryTimer);
    this.#expiryTimer = undefined;
    const released = this.#recent;
    if (released.length === 0) return;
    this.#recent = [];
    this.#notify();
    for (const { bitmap } of released) bitmap.close();
  }

  #setProblem(problem: PictureProblem): void {
    if (problem === this.#problem) return;
    this.#problem = problem;
    this.#notify();
  }

  #notify(): void {
    for (const listener of this.#listeners) listener();
  }
}
