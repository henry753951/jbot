import { useEffect, useRef } from "react";
import type { RefObject } from "react";
import { LinearFilter, SRGBColorSpace, Texture } from "three";
import { useThree } from "@react-three/fiber";

import type { CameraPose, FacePicture } from "../../scene/PhoneCamera";
import { uprightTurns } from "../../scene/picture";
import type { CameraPicture } from "./cameraPicture";

function pictureTexture(bitmap: ImageBitmap): Texture<ImageBitmap> {
  const texture = new Texture(bitmap);
  texture.colorSpace = SRGBColorSpace;
  // ImageBitmaps upload as decoded; the face's UVs put the top row at v = 0.
  texture.flipY = false;
  texture.generateMipmaps = false;
  texture.minFilter = LinearFilter;
  texture.needsUpdate = true;
  return texture;
}

/**
 * The camera picture as one GPU texture for the frustum's far face. Each new
 * frame of the same size is uploaded into the same texture and only redraws
 * the scene; a new size (rare: the frame size setting changed) needs new
 * texture storage, so it replaces the texture and the object in the ref.
 * Frames without a capture pose are oriented by the phone's live pose.
 */
export function usePictureTexture(
  source: CameraPicture,
  livePose: RefObject<CameraPose | null>,
): RefObject<FacePicture | null> {
  const invalidate = useThree((state) => state.invalidate);
  const face = useRef<FacePicture | null>(null);
  useEffect(() => {
    let texture: Texture<ImageBitmap> | undefined;
    const update = () => {
      const picture = source.picture;
      if (picture === undefined) {
        texture?.dispose();
        texture = undefined;
        face.current = null;
        invalidate();
        return;
      }
      const { bitmap, width, height, cameraPose } = picture;
      const turns = uprightTurns(
        width,
        height,
        cameraPose?.orientation ?? livePose.current?.quaternion,
      );
      if (texture?.image.width === width && texture.image.height === height) {
        texture.image = bitmap;
        texture.needsUpdate = true;
      } else {
        texture?.dispose();
        texture = pictureTexture(bitmap);
      }
      const current = face.current;
      if (current?.texture !== texture || current.turns !== turns) {
        face.current = { texture, turns, aspect: width / height };
      }
      invalidate();
    };
    update();
    const unsubscribe = source.subscribe(update);
    return () => {
      unsubscribe();
      texture?.dispose();
      face.current = null;
    };
  }, [source, livePose, invalidate]);
  return face;
}
