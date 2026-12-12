from io import BytesIO
from typing import Final

import numpy as np

# Registers HEIF with Pillow on import.
import pillow_heif.HeifImagePlugin  # noqa: F401  # pyright: ignore[reportUnusedImport]
from PIL import Image

from jbot.v1.perception_pb2 import (
    IMAGE_ENCODING_HEIC,
    IMAGE_ENCODING_JPEG,
    CameraFrame,
    ImageEncoding,
)
from jbot_inference.detector import RgbImage

_PILLOW_FORMATS: Final = {IMAGE_ENCODING_JPEG: "JPEG", IMAGE_ENCODING_HEIC: "HEIF"}


class ImageDecodeError(ValueError):
    """A camera frame whose image cannot be decoded."""


def decode_frame(frame: CameraFrame) -> RgbImage:
    """The frame's pixels. Frames are encoded upright, so EXIF orientation is ignored."""
    pillow_format = _PILLOW_FORMATS.get(frame.encoding)
    if pillow_format is None:
        raise ImageDecodeError(f"unsupported encoding {ImageEncoding.Name(frame.encoding)}")
    try:
        with Image.open(BytesIO(frame.data), formats=[pillow_format]) as image:
            return np.asarray(image.convert("RGB"))
    # Pillow raises OSError (UnidentifiedImageError, truncated data); its HEIF plugin ValueError.
    except (OSError, ValueError) as error:
        raise ImageDecodeError(f"frame {frame.frame_id} does not decode: {error}") from error
