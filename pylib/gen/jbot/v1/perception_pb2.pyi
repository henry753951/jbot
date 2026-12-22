from jbot.v1 import common_pb2 as _common_pb2
from google.protobuf.internal import containers as _containers
from google.protobuf.internal import enum_type_wrapper as _enum_type_wrapper
from google.protobuf import descriptor as _descriptor
from google.protobuf import message as _message
from collections.abc import Iterable as _Iterable, Mapping as _Mapping
from typing import ClassVar as _ClassVar, Optional as _Optional, Union as _Union

DESCRIPTOR: _descriptor.FileDescriptor

class ImageEncoding(int, metaclass=_enum_type_wrapper.EnumTypeWrapper):
    __slots__ = ()
    IMAGE_ENCODING_UNSPECIFIED: _ClassVar[ImageEncoding]
    IMAGE_ENCODING_JPEG: _ClassVar[ImageEncoding]
    IMAGE_ENCODING_HEIC: _ClassVar[ImageEncoding]

class InferenceBackend(int, metaclass=_enum_type_wrapper.EnumTypeWrapper):
    __slots__ = ()
    INFERENCE_BACKEND_UNSPECIFIED: _ClassVar[InferenceBackend]
    INFERENCE_BACKEND_OFF: _ClassVar[InferenceBackend]
    INFERENCE_BACKEND_ON_DEVICE: _ClassVar[InferenceBackend]
    INFERENCE_BACKEND_REMOTE: _ClassVar[InferenceBackend]
IMAGE_ENCODING_UNSPECIFIED: ImageEncoding
IMAGE_ENCODING_JPEG: ImageEncoding
IMAGE_ENCODING_HEIC: ImageEncoding
INFERENCE_BACKEND_UNSPECIFIED: InferenceBackend
INFERENCE_BACKEND_OFF: InferenceBackend
INFERENCE_BACKEND_ON_DEVICE: InferenceBackend
INFERENCE_BACKEND_REMOTE: InferenceBackend

class CameraIntrinsics(_message.Message):
    __slots__ = ("fx", "fy", "cx", "cy")
    FX_FIELD_NUMBER: _ClassVar[int]
    FY_FIELD_NUMBER: _ClassVar[int]
    CX_FIELD_NUMBER: _ClassVar[int]
    CY_FIELD_NUMBER: _ClassVar[int]
    fx: float
    fy: float
    cx: float
    cy: float
    def __init__(self, fx: _Optional[float] = ..., fy: _Optional[float] = ..., cx: _Optional[float] = ..., cy: _Optional[float] = ...) -> None: ...

class CameraFrame(_message.Message):
    __slots__ = ("frame_id", "captured_at_unix_ns", "width", "height", "encoding", "data", "intrinsics", "camera_pose")
    FRAME_ID_FIELD_NUMBER: _ClassVar[int]
    CAPTURED_AT_UNIX_NS_FIELD_NUMBER: _ClassVar[int]
    WIDTH_FIELD_NUMBER: _ClassVar[int]
    HEIGHT_FIELD_NUMBER: _ClassVar[int]
    ENCODING_FIELD_NUMBER: _ClassVar[int]
    DATA_FIELD_NUMBER: _ClassVar[int]
    INTRINSICS_FIELD_NUMBER: _ClassVar[int]
    CAMERA_POSE_FIELD_NUMBER: _ClassVar[int]
    frame_id: int
    captured_at_unix_ns: int
    width: int
    height: int
    encoding: ImageEncoding
    data: bytes
    intrinsics: CameraIntrinsics
    camera_pose: _common_pb2.Pose
    def __init__(self, frame_id: _Optional[int] = ..., captured_at_unix_ns: _Optional[int] = ..., width: _Optional[int] = ..., height: _Optional[int] = ..., encoding: _Optional[_Union[ImageEncoding, str]] = ..., data: _Optional[bytes] = ..., intrinsics: _Optional[_Union[CameraIntrinsics, _Mapping]] = ..., camera_pose: _Optional[_Union[_common_pb2.Pose, _Mapping]] = ...) -> None: ...

class BoundingBox(_message.Message):
    __slots__ = ("x", "y", "width", "height")
    X_FIELD_NUMBER: _ClassVar[int]
    Y_FIELD_NUMBER: _ClassVar[int]
    WIDTH_FIELD_NUMBER: _ClassVar[int]
    HEIGHT_FIELD_NUMBER: _ClassVar[int]
    x: float
    y: float
    width: float
    height: float
    def __init__(self, x: _Optional[float] = ..., y: _Optional[float] = ..., width: _Optional[float] = ..., height: _Optional[float] = ...) -> None: ...

class Detection(_message.Message):
    __slots__ = ("box", "class_id", "label", "confidence", "track_id", "position")
    BOX_FIELD_NUMBER: _ClassVar[int]
    CLASS_ID_FIELD_NUMBER: _ClassVar[int]
    LABEL_FIELD_NUMBER: _ClassVar[int]
    CONFIDENCE_FIELD_NUMBER: _ClassVar[int]
    TRACK_ID_FIELD_NUMBER: _ClassVar[int]
    POSITION_FIELD_NUMBER: _ClassVar[int]
    box: BoundingBox
    class_id: int
    label: str
    confidence: float
    track_id: int
    position: _common_pb2.Vector3
    def __init__(self, box: _Optional[_Union[BoundingBox, _Mapping]] = ..., class_id: _Optional[int] = ..., label: _Optional[str] = ..., confidence: _Optional[float] = ..., track_id: _Optional[int] = ..., position: _Optional[_Union[_common_pb2.Vector3, _Mapping]] = ...) -> None: ...

class Detections(_message.Message):
    __slots__ = ("frame_id", "captured_at_unix_ns", "detections", "model", "backend", "inference_ms", "room_id")
    FRAME_ID_FIELD_NUMBER: _ClassVar[int]
    CAPTURED_AT_UNIX_NS_FIELD_NUMBER: _ClassVar[int]
    DETECTIONS_FIELD_NUMBER: _ClassVar[int]
    MODEL_FIELD_NUMBER: _ClassVar[int]
    BACKEND_FIELD_NUMBER: _ClassVar[int]
    INFERENCE_MS_FIELD_NUMBER: _ClassVar[int]
    ROOM_ID_FIELD_NUMBER: _ClassVar[int]
    frame_id: int
    captured_at_unix_ns: int
    detections: _containers.RepeatedCompositeFieldContainer[Detection]
    model: str
    backend: InferenceBackend
    inference_ms: float
    room_id: str
    def __init__(self, frame_id: _Optional[int] = ..., captured_at_unix_ns: _Optional[int] = ..., detections: _Optional[_Iterable[_Union[Detection, _Mapping]]] = ..., model: _Optional[str] = ..., backend: _Optional[_Union[InferenceBackend, str]] = ..., inference_ms: _Optional[float] = ..., room_id: _Optional[str] = ...) -> None: ...

class PerceptionConfig(_message.Message):
    __slots__ = ("backend", "model", "confidence_threshold", "max_fps", "frame_max_side", "frame_quality", "on_device_max_fps")
    BACKEND_FIELD_NUMBER: _ClassVar[int]
    MODEL_FIELD_NUMBER: _ClassVar[int]
    CONFIDENCE_THRESHOLD_FIELD_NUMBER: _ClassVar[int]
    MAX_FPS_FIELD_NUMBER: _ClassVar[int]
    FRAME_MAX_SIDE_FIELD_NUMBER: _ClassVar[int]
    FRAME_QUALITY_FIELD_NUMBER: _ClassVar[int]
    ON_DEVICE_MAX_FPS_FIELD_NUMBER: _ClassVar[int]
    backend: InferenceBackend
    model: str
    confidence_threshold: float
    max_fps: int
    frame_max_side: int
    frame_quality: float
    on_device_max_fps: int
    def __init__(self, backend: _Optional[_Union[InferenceBackend, str]] = ..., model: _Optional[str] = ..., confidence_threshold: _Optional[float] = ..., max_fps: _Optional[int] = ..., frame_max_side: _Optional[int] = ..., frame_quality: _Optional[float] = ..., on_device_max_fps: _Optional[int] = ...) -> None: ...
