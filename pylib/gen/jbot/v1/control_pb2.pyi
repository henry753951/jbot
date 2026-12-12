from jbot.v1 import sync_pb2 as _sync_pb2
from google.protobuf.internal import enum_type_wrapper as _enum_type_wrapper
from google.protobuf import descriptor as _descriptor
from google.protobuf import message as _message
from collections.abc import Mapping as _Mapping
from typing import ClassVar as _ClassVar, Optional as _Optional, Union as _Union

DESCRIPTOR: _descriptor.FileDescriptor

class ControlMode(int, metaclass=_enum_type_wrapper.EnumTypeWrapper):
    __slots__ = ()
    CONTROL_MODE_UNSPECIFIED: _ClassVar[ControlMode]
    CONTROL_MODE_MANUAL: _ClassVar[ControlMode]
    CONTROL_MODE_AUTONOMOUS: _ClassVar[ControlMode]
    CONTROL_MODE_CALIBRATION: _ClassVar[ControlMode]
    CONTROL_MODE_ESTOPPED: _ClassVar[ControlMode]
CONTROL_MODE_UNSPECIFIED: ControlMode
CONTROL_MODE_MANUAL: ControlMode
CONTROL_MODE_AUTONOMOUS: ControlMode
CONTROL_MODE_CALIBRATION: ControlMode
CONTROL_MODE_ESTOPPED: ControlMode

class ControlState(_message.Message):
    __slots__ = ("mode", "pilot", "estopped_by", "estop_reason")
    MODE_FIELD_NUMBER: _ClassVar[int]
    PILOT_FIELD_NUMBER: _ClassVar[int]
    ESTOPPED_BY_FIELD_NUMBER: _ClassVar[int]
    ESTOP_REASON_FIELD_NUMBER: _ClassVar[int]
    mode: ControlMode
    pilot: _sync_pb2.Sender
    estopped_by: _sync_pb2.Sender
    estop_reason: str
    def __init__(self, mode: _Optional[_Union[ControlMode, str]] = ..., pilot: _Optional[_Union[_sync_pb2.Sender, _Mapping]] = ..., estopped_by: _Optional[_Union[_sync_pb2.Sender, _Mapping]] = ..., estop_reason: _Optional[str] = ...) -> None: ...

class SetControlMode(_message.Message):
    __slots__ = ("mode", "pilot")
    MODE_FIELD_NUMBER: _ClassVar[int]
    PILOT_FIELD_NUMBER: _ClassVar[int]
    mode: ControlMode
    pilot: _sync_pb2.Sender
    def __init__(self, mode: _Optional[_Union[ControlMode, str]] = ..., pilot: _Optional[_Union[_sync_pb2.Sender, _Mapping]] = ...) -> None: ...

class SetEstop(_message.Message):
    __slots__ = ("engaged", "reason")
    ENGAGED_FIELD_NUMBER: _ClassVar[int]
    REASON_FIELD_NUMBER: _ClassVar[int]
    engaged: bool
    reason: str
    def __init__(self, engaged: _Optional[bool] = ..., reason: _Optional[str] = ...) -> None: ...
