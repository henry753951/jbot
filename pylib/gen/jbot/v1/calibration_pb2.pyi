from google.protobuf.internal import enum_type_wrapper as _enum_type_wrapper
from google.protobuf import descriptor as _descriptor
from google.protobuf import message as _message
from typing import ClassVar as _ClassVar, Optional as _Optional, Union as _Union

DESCRIPTOR: _descriptor.FileDescriptor

class CalibrationPhase(int, metaclass=_enum_type_wrapper.EnumTypeWrapper):
    __slots__ = ()
    CALIBRATION_PHASE_UNSPECIFIED: _ClassVar[CalibrationPhase]
    CALIBRATION_PHASE_IDLE: _ClassVar[CalibrationPhase]
    CALIBRATION_PHASE_SCHEDULED: _ClassVar[CalibrationPhase]
    CALIBRATION_PHASE_RUNNING: _ClassVar[CalibrationPhase]
    CALIBRATION_PHASE_SUCCEEDED: _ClassVar[CalibrationPhase]
    CALIBRATION_PHASE_FAILED: _ClassVar[CalibrationPhase]
CALIBRATION_PHASE_UNSPECIFIED: CalibrationPhase
CALIBRATION_PHASE_IDLE: CalibrationPhase
CALIBRATION_PHASE_SCHEDULED: CalibrationPhase
CALIBRATION_PHASE_RUNNING: CalibrationPhase
CALIBRATION_PHASE_SUCCEEDED: CalibrationPhase
CALIBRATION_PHASE_FAILED: CalibrationPhase

class StartCalibration(_message.Message):
    __slots__ = ("start_at_unix_ns",)
    START_AT_UNIX_NS_FIELD_NUMBER: _ClassVar[int]
    start_at_unix_ns: int
    def __init__(self, start_at_unix_ns: _Optional[int] = ...) -> None: ...

class CancelCalibration(_message.Message):
    __slots__ = ()
    def __init__(self) -> None: ...

class CalibrationStatus(_message.Message):
    __slots__ = ("phase", "start_at_unix_ns", "progress", "message")
    PHASE_FIELD_NUMBER: _ClassVar[int]
    START_AT_UNIX_NS_FIELD_NUMBER: _ClassVar[int]
    PROGRESS_FIELD_NUMBER: _ClassVar[int]
    MESSAGE_FIELD_NUMBER: _ClassVar[int]
    phase: CalibrationPhase
    start_at_unix_ns: int
    progress: float
    message: str
    def __init__(self, phase: _Optional[_Union[CalibrationPhase, str]] = ..., start_at_unix_ns: _Optional[int] = ..., progress: _Optional[float] = ..., message: _Optional[str] = ...) -> None: ...

class DriveObservation(_message.Message):
    __slots__ = ("windows", "left_ratio", "right_ratio", "spread", "captured_at_unix_ns", "left_trim", "right_trim", "check_calibration")
    WINDOWS_FIELD_NUMBER: _ClassVar[int]
    LEFT_RATIO_FIELD_NUMBER: _ClassVar[int]
    RIGHT_RATIO_FIELD_NUMBER: _ClassVar[int]
    SPREAD_FIELD_NUMBER: _ClassVar[int]
    CAPTURED_AT_UNIX_NS_FIELD_NUMBER: _ClassVar[int]
    LEFT_TRIM_FIELD_NUMBER: _ClassVar[int]
    RIGHT_TRIM_FIELD_NUMBER: _ClassVar[int]
    CHECK_CALIBRATION_FIELD_NUMBER: _ClassVar[int]
    windows: int
    left_ratio: float
    right_ratio: float
    spread: float
    captured_at_unix_ns: int
    left_trim: float
    right_trim: float
    check_calibration: bool
    def __init__(self, windows: _Optional[int] = ..., left_ratio: _Optional[float] = ..., right_ratio: _Optional[float] = ..., spread: _Optional[float] = ..., captured_at_unix_ns: _Optional[int] = ..., left_trim: _Optional[float] = ..., right_trim: _Optional[float] = ..., check_calibration: _Optional[bool] = ...) -> None: ...
