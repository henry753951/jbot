import type { BoundingBox, Detection } from "../../gen/proto/jbot/v1/perception_pb";

/** Results older than this, by capture time, are not drawn. */
export const STALE_RESULT_MS = 1_000;

export interface Rect {
  x: number;
  y: number;
  width: number;
  height: number;
}

/** What the overlay needs of a frame or of a result: which capture it was. */
export interface Capture {
  frameId: bigint;
  /** Hub clock, Unix ms. */
  capturedAtMs: number;
}

/**
 * Which of the `recent` pictures (oldest first) to show, and the detections
 * to draw on it. Results trail the picture by the inference latency, so the
 * picture a fresh result was computed from is shown with it while it is still
 * held: boxes then always sit on what the detector saw, at the cost of a
 * frame or two of delay. Otherwise the newest picture is shown, with the
 * result drawn only if it is fresh. A result is stale once captured more than
 * `STALE_RESULT_MS` before `nowMs` (hub clock), or that far from the picture.
 */
export function pictureWithDetections<P extends Capture>(
  recent: readonly P[],
  result: (Capture & { detections: Detection[] }) | undefined,
  nowMs: number,
): { picture: P; detections: Detection[]; isExact: boolean } | undefined {
  const newest = recent.at(-1);
  if (newest === undefined) return undefined;
  if (result === undefined || nowMs - result.capturedAtMs > STALE_RESULT_MS) {
    return { picture: newest, detections: [], isExact: false };
  }
  const exact = recent.find((picture) => picture.frameId === result.frameId);
  if (exact !== undefined) return { picture: exact, detections: result.detections, isExact: true };
  const isNear = Math.abs(newest.capturedAtMs - result.capturedAtMs) <= STALE_RESULT_MS;
  return { picture: newest, detections: isNear ? result.detections : [], isExact: false };
}

/** The largest rectangle of `aspect` (width over height) centred in `area`: letterboxing. */
export function containRect(aspect: number, area: { width: number; height: number }): Rect {
  const width = Math.min(area.width, area.height * aspect);
  const height = width / aspect;
  return { x: (area.width - width) / 2, y: (area.height - height) / 2, width, height };
}

/**
 * A detection's box in the coordinates the picture is drawn in. Boxes are
 * normalised to the upright image, origin top left, which is how the picture
 * is drawn, so only scale and offset apply.
 */
export function boxRect(box: BoundingBox, picture: Rect): Rect {
  return {
    x: picture.x + box.x * picture.width,
    y: picture.y + box.y * picture.height,
    width: box.width * picture.width,
    height: box.height * picture.height,
  };
}

/**
 * Where a box's label of `size` goes: on top of the box's top edge, or just
 * inside it when the box touches the picture's top; moved left so it never
 * runs past the picture's right edge, where the card would cut it off or it
 * would sit on the letterbox.
 */
export function labelRect(box: Rect, picture: Rect, size: { width: number; height: number }): Rect {
  const y = box.y - picture.y >= size.height ? box.y - size.height : box.y;
  const x = Math.max(picture.x, Math.min(box.x, picture.x + picture.width - size.width));
  return { x, y, ...size };
}

/** "person 87%". */
export function detectionLabel({ label, classId, confidence }: Detection): string {
  return `${label === "" ? `class ${String(classId)}` : label} ${String(Math.round(confidence * 100))}%`;
}
