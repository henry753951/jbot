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
    __slots__ = ("pose", "tracking", "captured_at_unix_ns", "room_id")
    POSE_FIELD_NUMBER: _ClassVar[int]
    TRACKING_FIELD_NUMBER: _ClassVar[int]
    CAPTURED_AT_UNIX_NS_FIELD_NUMBER: _ClassVar[int]
    ROOM_ID_FIELD_NUMBER: _ClassVar[int]
    pose: _common_pb2.Pose
    tracking: TrackingState
    captured_at_unix_ns: int
    room_id: str
    def __init__(self, pose: _Optional[_Union[_common_pb2.Pose, _Mapping]] = ..., tracking: _Optional[_Union[TrackingState, str]] = ..., captured_at_unix_ns: _Optional[int] = ..., room_id: _Optional[str] = ...) -> None: ...

class RoomSurface(_message.Message):
    __slots__ = ("kind", "pose", "size", "polygon")
    KIND_FIELD_NUMBER: _ClassVar[int]
    POSE_FIELD_NUMBER: _ClassVar[int]
    SIZE_FIELD_NUMBER: _ClassVar[int]
    POLYGON_FIELD_NUMBER: _ClassVar[int]
    kind: SurfaceKind
    pose: _common_pb2.Pose
    size: _common_pb2.Vector3
    polygon: _containers.RepeatedCompositeFieldContainer[_common_pb2.Vector3]
    def __init__(self, kind: _Optional[_Union[SurfaceKind, str]] = ..., pose: _Optional[_Union[_common_pb2.Pose, _Mapping]] = ..., size: _Optional[_Union[_common_pb2.Vector3, _Mapping]] = ..., polygon: _Optional[_Iterable[_Union[_common_pb2.Vector3, _Mapping]]] = ...) -> None: ...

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
    __slots__ = ("id", "name", "scanned_at_unix_ns", "surfaces", "objects", "sections")
    ID_FIELD_NUMBER: _ClassVar[int]
    NAME_FIELD_NUMBER: _ClassVar[int]
    SCANNED_AT_UNIX_NS_FIELD_NUMBER: _ClassVar[int]
    SURFACES_FIELD_NUMBER: _ClassVar[int]
    OBJECTS_FIELD_NUMBER: _ClassVar[int]
    SECTIONS_FIELD_NUMBER: _ClassVar[int]
    id: str
    name: str
    scanned_at_unix_ns: int
    surfaces: _containers.RepeatedCompositeFieldContainer[RoomSurface]
    objects: _containers.RepeatedCompositeFieldContainer[RoomObject]
    sections: _containers.RepeatedCompositeFieldContainer[RoomSection]
    def __init__(self, id: _Optional[str] = ..., name: _Optional[str] = ..., scanned_at_unix_ns: _Optional[int] = ..., surfaces: _Optional[_Iterable[_Union[RoomSurface, _Mapping]]] = ..., objects: _Optional[_Iterable[_Union[RoomObject, _Mapping]]] = ..., sections: _Optional[_Iterable[_Union[RoomSection, _Mapping]]] = ...) -> None: ...

class RoomSection(_message.Message):
    __slots__ = ("label", "center")
    LABEL_FIELD_NUMBER: _ClassVar[int]
    CENTER_FIELD_NUMBER: _ClassVar[int]
    label: str
    center: _common_pb2.Vector3
    def __init__(self, label: _Optional[str] = ..., center: _Optional[_Union[_common_pb2.Vector3, _Mapping]] = ...) -> None: ...

class RoomLibrary(_message.Message):
    __slots__ = ("maps",)
    MAPS_FIELD_NUMBER: _ClassVar[int]
    maps: _containers.RepeatedCompositeFieldContainer[RoomMap]
    def __init__(self, maps: _Optional[_Iterable[_Union[RoomMap, _Mapping]]] = ...) -> None: ...

class MapLabel(_message.Message):
    __slots__ = ("key", "text", "center", "width_m", "depth_m")
    KEY_FIELD_NUMBER: _ClassVar[int]
    TEXT_FIELD_NUMBER: _ClassVar[int]
    CENTER_FIELD_NUMBER: _ClassVar[int]
    WIDTH_M_FIELD_NUMBER: _ClassVar[int]
    DEPTH_M_FIELD_NUMBER: _ClassVar[int]
    key: str
    text: str
    center: _common_pb2.Vector3
    width_m: float
    depth_m: float
    def __init__(self, key: _Optional[str] = ..., text: _Optional[str] = ..., center: _Optional[_Union[_common_pb2.Vector3, _Mapping]] = ..., width_m: _Optional[float] = ..., depth_m: _Optional[float] = ...) -> None: ...

class RoomLabels(_message.Message):
    __slots__ = ("room_id", "scanned_at_unix_ns", "labels", "title")
    ROOM_ID_FIELD_NUMBER: _ClassVar[int]
    SCANNED_AT_UNIX_NS_FIELD_NUMBER: _ClassVar[int]
    LABELS_FIELD_NUMBER: _ClassVar[int]
    TITLE_FIELD_NUMBER: _ClassVar[int]
    room_id: str
    scanned_at_unix_ns: int
    labels: _containers.RepeatedCompositeFieldContainer[MapLabel]
    title: str
    def __init__(self, room_id: _Optional[str] = ..., scanned_at_unix_ns: _Optional[int] = ..., labels: _Optional[_Iterable[_Union[MapLabel, _Mapping]]] = ..., title: _Optional[str] = ...) -> None: ...

class MapAnnotations(_message.Message):
    __slots__ = ("rooms",)
    ROOMS_FIELD_NUMBER: _ClassVar[int]
    rooms: _containers.RepeatedCompositeFieldContainer[RoomLabels]
    def __init__(self, rooms: _Optional[_Iterable[_Union[RoomLabels, _Mapping]]] = ...) -> None: ...

class PhoneMount(_message.Message):
    __slots__ = ("forward_m", "left_m", "yaw_rad")
    FORWARD_M_FIELD_NUMBER: _ClassVar[int]
    LEFT_M_FIELD_NUMBER: _ClassVar[int]
    YAW_RAD_FIELD_NUMBER: _ClassVar[int]
    forward_m: float
    left_m: float
    yaw_rad: float
    def __init__(self, forward_m: _Optional[float] = ..., left_m: _Optional[float] = ..., yaw_rad: _Optional[float] = ...) -> None: ...

class SurfaceUpdate(_message.Message):
    __slots__ = ("room_id", "session_id", "revision", "snapshot", "added", "removed")
    ROOM_ID_FIELD_NUMBER: _ClassVar[int]
    SESSION_ID_FIELD_NUMBER: _ClassVar[int]
    REVISION_FIELD_NUMBER: _ClassVar[int]
    SNAPSHOT_FIELD_NUMBER: _ClassVar[int]
    ADDED_FIELD_NUMBER: _ClassVar[int]
    REMOVED_FIELD_NUMBER: _ClassVar[int]
    room_id: str
    session_id: str
    revision: int
    snapshot: bool
    added: _containers.RepeatedScalarFieldContainer[int]
    removed: _containers.RepeatedScalarFieldContainer[int]
    def __init__(self, room_id: _Optional[str] = ..., session_id: _Optional[str] = ..., revision: _Optional[int] = ..., snapshot: _Optional[bool] = ..., added: _Optional[_Iterable[int]] = ..., removed: _Optional[_Iterable[int]] = ...) -> None: ...

class SurfaceInterest(_message.Message):
    __slots__ = ("needs_snapshot", "active_check")
    NEEDS_SNAPSHOT_FIELD_NUMBER: _ClassVar[int]
    ACTIVE_CHECK_FIELD_NUMBER: _ClassVar[int]
    needs_snapshot: bool
    active_check: int
    def __init__(self, needs_snapshot: _Optional[bool] = ..., active_check: _Optional[int] = ...) -> None: ...

class RoutePreview(_message.Message):
    __slots__ = ("room_id", "waypoints", "path", "clearance_m", "body_width_m", "blocked_segments", "unknown_segments", "body_length_m", "depth_check", "no_route")
    ROOM_ID_FIELD_NUMBER: _ClassVar[int]
    WAYPOINTS_FIELD_NUMBER: _ClassVar[int]
    PATH_FIELD_NUMBER: _ClassVar[int]
    CLEARANCE_M_FIELD_NUMBER: _ClassVar[int]
    BODY_WIDTH_M_FIELD_NUMBER: _ClassVar[int]
    BLOCKED_SEGMENTS_FIELD_NUMBER: _ClassVar[int]
    UNKNOWN_SEGMENTS_FIELD_NUMBER: _ClassVar[int]
    BODY_LENGTH_M_FIELD_NUMBER: _ClassVar[int]
    DEPTH_CHECK_FIELD_NUMBER: _ClassVar[int]
    NO_ROUTE_FIELD_NUMBER: _ClassVar[int]
    room_id: str
    waypoints: _containers.RepeatedCompositeFieldContainer[_common_pb2.Vector3]
    path: _containers.RepeatedCompositeFieldContainer[_common_pb2.Vector3]
    clearance_m: float
    body_width_m: float
    blocked_segments: _containers.RepeatedScalarFieldContainer[int]
    unknown_segments: _containers.RepeatedScalarFieldContainer[int]
    body_length_m: float
    depth_check: int
    no_route: bool
    def __init__(self, room_id: _Optional[str] = ..., waypoints: _Optional[_Iterable[_Union[_common_pb2.Vector3, _Mapping]]] = ..., path: _Optional[_Iterable[_Union[_common_pb2.Vector3, _Mapping]]] = ..., clearance_m: _Optional[float] = ..., body_width_m: _Optional[float] = ..., blocked_segments: _Optional[_Iterable[int]] = ..., unknown_segments: _Optional[_Iterable[int]] = ..., body_length_m: _Optional[float] = ..., depth_check: _Optional[int] = ..., no_route: _Optional[bool] = ...) -> None: ...
