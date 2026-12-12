from jbot.v1 import common_pb2 as _common_pb2
from google.protobuf.internal import containers as _containers
from google.protobuf.internal import enum_type_wrapper as _enum_type_wrapper
from google.protobuf import descriptor as _descriptor
from google.protobuf import message as _message
from collections.abc import Iterable as _Iterable, Mapping as _Mapping
from typing import ClassVar as _ClassVar, Optional as _Optional, Union as _Union

DESCRIPTOR: _descriptor.FileDescriptor

class TrackingState(int, metaclass=_enum_type_wrapper.EnumTypeWrapper):
    __slots__ = ()
    TRACKING_STATE_UNSPECIFIED: _ClassVar[TrackingState]
    TRACKING_STATE_NO_MAP: _ClassVar[TrackingState]
    TRACKING_STATE_RELOCALIZING: _ClassVar[TrackingState]
    TRACKING_STATE_TRACKING: _ClassVar[TrackingState]
    TRACKING_STATE_LIMITED: _ClassVar[TrackingState]

class SurfaceKind(int, metaclass=_enum_type_wrapper.EnumTypeWrapper):
    __slots__ = ()
    SURFACE_KIND_UNSPECIFIED: _ClassVar[SurfaceKind]
    SURFACE_KIND_WALL: _ClassVar[SurfaceKind]
    SURFACE_KIND_DOOR: _ClassVar[SurfaceKind]
    SURFACE_KIND_WINDOW: _ClassVar[SurfaceKind]
    SURFACE_KIND_OPENING: _ClassVar[SurfaceKind]
    SURFACE_KIND_FLOOR: _ClassVar[SurfaceKind]
TRACKING_STATE_UNSPECIFIED: TrackingState
TRACKING_STATE_NO_MAP: TrackingState
TRACKING_STATE_RELOCALIZING: TrackingState
TRACKING_STATE_TRACKING: TrackingState
TRACKING_STATE_LIMITED: TrackingState
SURFACE_KIND_UNSPECIFIED: SurfaceKind
SURFACE_KIND_WALL: SurfaceKind
SURFACE_KIND_DOOR: SurfaceKind
SURFACE_KIND_WINDOW: SurfaceKind
SURFACE_KIND_OPENING: SurfaceKind
SURFACE_KIND_FLOOR: SurfaceKind

class PhonePose(_message.Message):
    __slots__ = ("pose", "tracking", "captured_at_unix_ns")
    POSE_FIELD_NUMBER: _ClassVar[int]
    TRACKING_FIELD_NUMBER: _ClassVar[int]
    CAPTURED_AT_UNIX_NS_FIELD_NUMBER: _ClassVar[int]
    pose: _common_pb2.Pose
    tracking: TrackingState
    captured_at_unix_ns: int
    def __init__(self, pose: _Optional[_Union[_common_pb2.Pose, _Mapping]] = ..., tracking: _Optional[_Union[TrackingState, str]] = ..., captured_at_unix_ns: _Optional[int] = ...) -> None: ...

class RoomSurface(_message.Message):
    __slots__ = ("kind", "pose", "size")
    KIND_FIELD_NUMBER: _ClassVar[int]
    POSE_FIELD_NUMBER: _ClassVar[int]
    SIZE_FIELD_NUMBER: _ClassVar[int]
    kind: SurfaceKind
    pose: _common_pb2.Pose
    size: _common_pb2.Vector3
    def __init__(self, kind: _Optional[_Union[SurfaceKind, str]] = ..., pose: _Optional[_Union[_common_pb2.Pose, _Mapping]] = ..., size: _Optional[_Union[_common_pb2.Vector3, _Mapping]] = ...) -> None: ...

class RoomObject(_message.Message):
    __slots__ = ("category", "pose", "size")
    CATEGORY_FIELD_NUMBER: _ClassVar[int]
    POSE_FIELD_NUMBER: _ClassVar[int]
    SIZE_FIELD_NUMBER: _ClassVar[int]
    category: str
    pose: _common_pb2.Pose
    size: _common_pb2.Vector3
    def __init__(self, category: _Optional[str] = ..., pose: _Optional[_Union[_common_pb2.Pose, _Mapping]] = ..., size: _Optional[_Union[_common_pb2.Vector3, _Mapping]] = ...) -> None: ...

class RoomMap(_message.Message):
    __slots__ = ("id", "name", "scanned_at_unix_ns", "surfaces", "objects")
    ID_FIELD_NUMBER: _ClassVar[int]
    NAME_FIELD_NUMBER: _ClassVar[int]
    SCANNED_AT_UNIX_NS_FIELD_NUMBER: _ClassVar[int]
    SURFACES_FIELD_NUMBER: _ClassVar[int]
    OBJECTS_FIELD_NUMBER: _ClassVar[int]
    id: str
    name: str
    scanned_at_unix_ns: int
    surfaces: _containers.RepeatedCompositeFieldContainer[RoomSurface]
    objects: _containers.RepeatedCompositeFieldContainer[RoomObject]
    def __init__(self, id: _Optional[str] = ..., name: _Optional[str] = ..., scanned_at_unix_ns: _Optional[int] = ..., surfaces: _Optional[_Iterable[_Union[RoomSurface, _Mapping]]] = ..., objects: _Optional[_Iterable[_Union[RoomObject, _Mapping]]] = ...) -> None: ...

class PhoneMount(_message.Message):
    __slots__ = ("forward_m", "left_m", "yaw_rad")
    FORWARD_M_FIELD_NUMBER: _ClassVar[int]
    LEFT_M_FIELD_NUMBER: _ClassVar[int]
    YAW_RAD_FIELD_NUMBER: _ClassVar[int]
    forward_m: float
    left_m: float
    yaw_rad: float
    def __init__(self, forward_m: _Optional[float] = ..., left_m: _Optional[float] = ..., yaw_rad: _Optional[float] = ...) -> None: ...
