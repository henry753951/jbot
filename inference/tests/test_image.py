from io import BytesIO

import pillow_heif
import pytest
from PIL import Image

from jbot.v1.perception_pb2 import (
    IMAGE_ENCODING_HEIC,
    IMAGE_ENCODING_JPEG,
    IMAGE_ENCODING_UNSPECIFIED,
    CameraFrame,
    ImageEncoding,
)
from jbot_inference.image import ImageDecodeError, decode_frame

from .conftest import encode


def test_jpeg_frames_decode_to_rgb_pixels() -> None:
    frame = CameraFrame(encoding=IMAGE_ENCODING_JPEG, data=encode(64, 32))

    image = decode_frame(frame)

    assert image.shape == (32, 64, 3)
    assert image[16, 32].tolist() == pytest.approx([200, 30, 10], abs=12)


def test_heic_frames_decode_to_rgb_pixels() -> None:
    heic = BytesIO()
    pillow_heif.from_pillow(Image.new("RGB", (64, 32), (200, 30, 10))).save(heic, quality=95)
    frame = CameraFrame(encoding=IMAGE_ENCODING_HEIC, data=heic.getvalue())

    image = decode_frame(frame)

    assert image.shape == (32, 64, 3)
    assert image[16, 32].tolist() == pytest.approx([200, 30, 10], abs=12)


@pytest.mark.parametrize(
    ("encoding", "data", "message"),
    [
        (IMAGE_ENCODING_UNSPECIFIED, encode(8, 8), "unsupported encoding"),
        (IMAGE_ENCODING_JPEG, b"\xff\xd8\xff" + bytes(50), "does not decode"),
        (IMAGE_ENCODING_JPEG, encode(8, 8, image_format="PNG"), "does not decode"),
        (IMAGE_ENCODING_HEIC, b"not a heic file" * 4, "does not decode"),
    ],
    ids=["unspecified", "truncated-jpeg", "png-labelled-jpeg", "garbage-heic"],
)
def test_frames_that_do_not_decode_raise(
    encoding: ImageEncoding, data: bytes, message: str
) -> None:
    with pytest.raises(ImageDecodeError, match=message):
        decode_frame(CameraFrame(frame_id=3, encoding=encoding, data=data))
