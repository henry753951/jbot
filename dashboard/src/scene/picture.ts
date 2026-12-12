import { Quaternion, Vector3 } from "three";

/**
 * Clockwise quarter turns that bring the camera sensor's image upright, as
 * the phone's `CGImagePropertyOrientation`: 0 `.up` (landscape, sensor +Y
 * up), 1 `.right` (portrait), 2 `.down`, 3 `.left`.
 */
export type QuarterTurns = 0 | 1 | 2 | 3;

/** For each turn, the camera-frame axis that points up in the upright image. */
const UP_AXES = [
  new Vector3(0, 1, 0),
  new Vector3(-1, 0, 0),
  new Vector3(0, -1, 0),
  new Vector3(1, 0, 0),
] as const;

const axis = new Vector3();
const rotation = new Quaternion();

/**
 * How an upright `camera/frame` image was turned from the sensor's. The
 * contract does not carry it, so it is inferred: a portrait image was turned
 * by an odd number of quarters, a landscape one by an even number, and of the
 * two the phone picked the one whose up is nearest the room's up, since its
 * interface follows gravity. Without a pose, the phone's usual portrait
 * `.right` or landscape `.up`.
 *
 * `orientation` is the camera's rotation in the room frame (+Y up), local -Z
 * looking out, local X along the sensor's long side.
 */
export function uprightTurns(
  width: number,
  height: number,
  orientation?: { x: number; y: number; z: number; w: number },
): QuarterTurns {
  const isPortrait = height > width;
  const candidates: [QuarterTurns, QuarterTurns] = isPortrait ? [1, 3] : [0, 2];
  if (orientation === undefined) return candidates[0];
  rotation.set(orientation.x, orientation.y, orientation.z, orientation.w).normalize();
  const rise = (turns: QuarterTurns) => axis.copy(UP_AXES[turns]).applyQuaternion(rotation).y;
  return rise(candidates[1]) > rise(candidates[0]) ? candidates[1] : candidates[0];
}

/**
 * Texture coordinates for the view's far face (vertices bottom left, bottom
 * right, top right, bottom left, top right, top left, in camera axes) that
 * show an upright picture as the camera saw it. The texture must not be
 * flipped on upload (`flipY` false), so v runs down from the image's top row.
 *
 * `imageAspect` is the upright image's width over height; `faceAspect` the
 * face's extent along camera X over Y. A picture of another shape is cropped
 * about its centre to fill the face, never stretched.
 */
export function farFaceUvs(
  turns: QuarterTurns,
  imageAspect: number,
  faceAspect: number,
): Float32Array {
  const isQuarter = turns % 2 === 1;
  const faceAspectInImage = isQuarter ? 1 / faceAspect : faceAspect;
  const keepS = imageAspect > faceAspectInImage ? faceAspectInImage / imageAspect : 1;
  const keepT = imageAspect < faceAspectInImage ? imageAspect / faceAspectInImage : 1;
  const corners: [number, number][] = [
    [0, 0],
    [1, 0],
    [1, 1],
    [0, 0],
    [1, 1],
    [0, 1],
  ];
  const uvs = new Float32Array(corners.length * 2);
  corners.forEach(([u, v], i) => {
    // (s, t): the upright image, origin top left, t down.
    const [s, t] =
      turns === 0 ? [u, 1 - v] : turns === 1 ? [v, u] : turns === 2 ? [1 - u, v] : [1 - v, 1 - u];
    uvs[i * 2] = 0.5 + (s - 0.5) * keepS;
    uvs[i * 2 + 1] = 0.5 + (t - 0.5) * keepT;
  });
  return uvs;
}
