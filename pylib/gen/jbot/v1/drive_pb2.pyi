from google.protobuf import descriptor as _descriptor
from google.protobuf import message as _message
from collections.abc import Mapping as _Mapping
from typing import ClassVar as _ClassVar, Optional as _Optional, Union as _Union

DESCRIPTOR: _descriptor.FileDescriptor

class DriveCommand(_message.Message):
    __slots__ = ("twist", "wheel_duty")
    TWIST_FIELD_NUMBER: _ClassVar[int]
    WHEEL_DUTY_FIELD_NUMBER: _ClassVar[int]
    twist: Twist
    wheel_duty: WheelDuty
    def __init__(self, twist: _Optional[_Union[Twist, _Mapping]] = ..., wheel_duty: _Optional[_Union[WheelDuty, _Mapping]] = ...) -> None: ...

class Twist(_message.Message):
    __slots__ = ("linear_mps", "angular_rps")
    LINEAR_MPS_FIELD_NUMBER: _ClassVar[int]
    ANGULAR_RPS_FIELD_NUMBER: _ClassVar[int]
    linear_mps: float
    angular_rps: float
    def __init__(self, linear_mps: _Optional[float] = ..., angular_rps: _Optional[float] = ...) -> None: ...

class WheelDuty(_message.Message):
    __slots__ = ("left", "right")
    LEFT_FIELD_NUMBER: _ClassVar[int]
    RIGHT_FIELD_NUMBER: _ClassVar[int]
    left: float
    right: float
    def __init__(self, left: _Optional[float] = ..., right: _Optional[float] = ...) -> None: ...

class DriveParams(_message.Message):
    __slots__ = ("left_mps_per_duty", "right_mps_per_duty", "left_deadband", "right_deadband", "track_width_m", "max_duty", "command_timeout_ms", "adaptive_trim")
    LEFT_MPS_PER_DUTY_FIELD_NUMBER: _ClassVar[int]
    RIGHT_MPS_PER_DUTY_FIELD_NUMBER: _ClassVar[int]
    LEFT_DEADBAND_FIELD_NUMBER: _ClassVar[int]
    RIGHT_DEADBAND_FIELD_NUMBER: _ClassVar[int]
    TRACK_WIDTH_M_FIELD_NUMBER: _ClassVar[int]
    MAX_DUTY_FIELD_NUMBER: _ClassVar[int]
    COMMAND_TIMEOUT_MS_FIELD_NUMBER: _ClassVar[int]
    ADAPTIVE_TRIM_FIELD_NUMBER: _ClassVar[int]
    left_mps_per_duty: float
    right_mps_per_duty: float
    left_deadband: float
    right_deadband: float
    track_width_m: float
    max_duty: float
    command_timeout_ms: int
    adaptive_trim: bool
    def __init__(self, left_mps_per_duty: _Optional[float] = ..., right_mps_per_duty: _Optional[float] = ..., left_deadband: _Optional[float] = ..., right_deadband: _Optional[float] = ..., track_width_m: _Optional[float] = ..., max_duty: _Optional[float] = ..., command_timeout_ms: _Optional[int] = ..., adaptive_trim: _Optional[bool] = ...) -> None: ...

class DriveState(_message.Message):
    __slots__ = ("applied", "timed_out")
    APPLIED_FIELD_NUMBER: _ClassVar[int]
    TIMED_OUT_FIELD_NUMBER: _ClassVar[int]
    applied: WheelDuty
    timed_out: bool
    def __init__(self, applied: _Optional[_Union[WheelDuty, _Mapping]] = ..., timed_out: _Optional[bool] = ...) -> None: ...
