"""Drive and phone-mount estimation from recorded test motions.

Pure functions. Robot frame: origin at the axle midpoint, +x forward, +y left,
angles counter-clockwise; world quantities are on the floor plane of
`geometry.Sample`.
"""

import math
from collections.abc import Sequence
from dataclasses import dataclass
from typing import Final

from jbot_robot.calibration.geometry import Sample, circular_mean, rotate, unwrapped_headings, wrap
from jbot_robot.calibration.linalg import SingularError, least_squares, slope

MIN_SAMPLES: Final = 4
TOO_FEW_POSES: Final = "Phone poses arrived too slowly or stopped; calibration needs 20 per second"
_MIN_SPIN_SWEEP_RAD: Final = 1.0
_MIN_STRAIGHT_TRAVEL_M: Final = 0.03
# Yaw from straights needs the mount, which needs the yaw; each round shrinks
# the error by about the heading change during a straight.
_ROUNDS: Final = 4

MAX_OFFSET_RMS_M: Final = 0.01
MAX_YAW_SPREAD_RAD: Final = 0.1
MAX_RELATIVE_RMS: Final = 0.1
TRACK_WIDTH_RANGE_M: Final = (0.05, 0.3)
MPS_PER_DUTY_RANGE: Final = (0.05, 2.0)
DEADBAND_TOLERANCE: Final = 0.02


class FitError(Exception):
    """The recorded motions cannot determine the model."""


@dataclass(frozen=True)
class Segment:
    """One constant-duty motion and the phone samples recorded after it settled."""

    left_duty: float
    right_duty: float
    samples: Sequence[Sample]

    @property
    def is_spin(self) -> bool:
        return self.left_duty == -self.right_duty != 0

    @property
    def is_straight(self) -> bool:
        return self.left_duty == self.right_duty != 0


@dataclass(frozen=True)
class Mount:
    """Phone camera position and heading in the robot frame."""

    forward_m: float
    left_m: float
    yaw_rad: float


@dataclass(frozen=True)
class Motion:
    """Steady velocities measured during a segment."""

    left_duty: float
    right_duty: float
    phone_forward_mps: float
    """Phone velocity along the robot's heading. The axle midpoint moves at
    this plus `angular_rps * mount.left_m`."""
    angular_rps: float


@dataclass(frozen=True)
class WheelFit:
    """Parameters of `drive.wheel_speed` for one wheel."""

    mps_per_duty: float
    deadband: float


@dataclass(frozen=True)
class DriveFit:
    left: WheelFit
    right: WheelFit
    track_width_m: float
    phone_left_m: float
    rms_mps: float
    """Residual of the wheel speed equations."""
    relative_rms: float
    """`rms_mps` over the RMS fitted wheel speed."""


@dataclass(frozen=True)
class CalibrationFit:
    drive: DriveFit
    mount: Mount
    offset_rms_m: float
    yaw_spread_rad: float


def fit_calibration(segments: Sequence[Segment]) -> CalibrationFit:
    """Fit the drive model and phone mount to recorded segments.

    Needs spins (phone forward offset, track width) and straights (mount yaw);
    every nonzero duty must be outside the wheel's deadband.
    """
    fit = _refine(segments, Mount(forward_m=0.0, left_m=0.0, yaw_rad=0.0))
    for _ in range(_ROUNDS - 1):
        fit = _refine(segments, fit.mount)
    return fit


def fit_phone_forward(spins: Sequence[Segment], yaw_rad: float) -> tuple[float, float]:
    """Phone offset ahead of the axle from spins, and the fit residual.

    Returns (forward_m, rms_m). During a spin the phone sits at a fixed offset
    from a fixed turning point: p = c + R(robot heading) (forward, left). The
    turning point lies on the axle but off its midpoint when the wheels differ,
    by an amount that depends on the duty, so each spin gets its own c and
    `left`; c is eliminated by subtracting the spin's means.
    """
    usable = [
        spin
        for spin in spins
        if len(spin.samples) >= MIN_SAMPLES and abs(_sweep(spin.samples)) >= _MIN_SPIN_SWEEP_RAD
    ]
    if len(usable) < 2:
        raise FitError("The spins did not turn far enough to locate the phone")
    rows: list[list[float]] = []
    rhs: list[float] = []
    for index, spin in enumerate(usable):
        headings = [h - yaw_rad for h in unwrapped_headings(spin.samples)]
        n = len(headings)
        mean_cos = sum(math.cos(h) for h in headings) / n
        mean_sin = sum(math.sin(h) for h in headings) / n
        mean_x = sum(s.x_m for s in spin.samples) / n
        mean_y = sum(s.y_m for s in spin.samples) / n
        for sample, heading in zip(spin.samples, headings, strict=True):
            cos, sin = math.cos(heading) - mean_cos, math.sin(heading) - mean_sin
            x_row = [cos] + [0.0] * len(usable)
            y_row = [sin] + [0.0] * len(usable)
            x_row[1 + index] = -sin
            y_row[1 + index] = cos
            rows += [x_row, y_row]
            rhs += [sample.x_m - mean_x, sample.y_m - mean_y]
    try:
        solution = least_squares(rows, rhs)
    except SingularError as error:
        raise FitError("The spins did not turn far enough to locate the phone") from error
    return solution[0], math.sqrt(2 * _sum_of_squares(rows, rhs, solution) / len(rows))


def fit_mount_yaw(straights: Sequence[Segment], mount: Mount) -> tuple[float, float]:
    """Camera heading relative to robot forward from straight runs.

    Returns (yaw_rad, spread_rad): the travel-weighted circular mean over the
    straights of (camera heading - direction the axle midpoint travelled) and
    its circular standard deviation. `mount` gives the offset to subtract; its
    yaw is the previous estimate.
    """
    estimates: list[tuple[float, float]] = []
    for straight in straights:
        if len(straight.samples) < MIN_SAMPLES:
            continue
        start = _axle_midpoint(straight.samples[0], mount)
        end = _axle_midpoint(straight.samples[-1], mount)
        travel = math.hypot(end[0] - start[0], end[1] - start[1])
        if travel < _MIN_STRAIGHT_TRAVEL_M:
            continue
        travel_rad = math.atan2(end[1] - start[1], end[0] - start[0])
        forward_rad = travel_rad if straight.left_duty > 0 else travel_rad + math.pi
        heading = circular_mean([s.heading_rad for s in straight.samples])
        estimates.append((wrap(heading - forward_rad), travel))
    if len(estimates) < 2:
        raise FitError("The straight runs were too short to find the phone's heading")
    total = sum(weight for _, weight in estimates)
    cos = sum(math.cos(yaw) * weight for yaw, weight in estimates) / total
    sin = sum(math.sin(yaw) * weight for yaw, weight in estimates) / total
    concentration = min(1.0, math.hypot(cos, sin))
    return math.atan2(sin, cos), math.sqrt(-2 * math.log(concentration))


def measure_motion(segment: Segment, yaw_rad: float) -> Motion:
    """Phone speed along the robot's heading and yaw rate over the segment."""
    samples = segment.samples
    if len(samples) < MIN_SAMPLES:
        raise FitError(TOO_FEW_POSES)
    headings = unwrapped_headings(samples)
    travelled = [0.0]
    for i in range(1, len(samples)):
        robot_heading = (headings[i - 1] + headings[i]) / 2 - yaw_rad
        dx = samples[i].x_m - samples[i - 1].x_m
        dy = samples[i].y_m - samples[i - 1].y_m
        travelled.append(
            travelled[-1] + dx * math.cos(robot_heading) + dy * math.sin(robot_heading)
        )
    times = [s.t_s for s in samples]
    try:
        return Motion(
            left_duty=segment.left_duty,
            right_duty=segment.right_duty,
            phone_forward_mps=slope(times, travelled),
            angular_rps=slope(times, headings),
        )
    except SingularError as error:
        raise FitError("Phone poses in a motion share one timestamp") from error


def fit_drive(motions: Sequence[Motion]) -> DriveFit:
    """Per-wheel speed-per-duty and deadband, track width and the phone's left offset.

    With phone speed u, yaw rate w, track b and phone offset l to the left, the
    axle midpoint moves at u + w l and the wheels at u + w l -+ w b / 2. A wheel
    at duty 0 stands still; any other duty must be past the deadband, where
    `drive.wheel_speed` is linear: sign(d) * (slope |d| - slope deadband). Each
    motion thus gives two linear equations in
    (slope_l, offset_l, slope_r, offset_r, b, l).
    """
    rows: list[list[float]] = []
    rhs: list[float] = []
    for motion in motions:
        w = motion.angular_rps
        for duty, columns, turn in (
            (motion.left_duty, (0, 1), w / 2),
            (motion.right_duty, (2, 3), -w / 2),
        ):
            row = [0.0, 0.0, 0.0, 0.0, turn, -w]
            if duty != 0:
                row[columns[0]] = duty
                row[columns[1]] = -math.copysign(1.0, duty)
            rows.append(row)
            rhs.append(motion.phone_forward_mps)
    try:
        solution = least_squares(rows, rhs)
    except SingularError as error:
        raise FitError("The motions do not determine both wheels and the track width") from error
    slope_l, offset_l, slope_r, offset_r, track, phone_left = solution
    rms = math.sqrt(_sum_of_squares(rows, rhs, solution) / len(rows))
    wheel_speeds = [
        sum(a * x for a, x in zip(row[:4], solution, strict=False)) for row in rows if any(row[:4])
    ]
    speed_rms = math.sqrt(sum(v * v for v in wheel_speeds) / len(wheel_speeds))
    return DriveFit(
        left=_wheel(slope_l, offset_l),
        right=_wheel(slope_r, offset_r),
        track_width_m=track,
        phone_left_m=phone_left,
        rms_mps=rms,
        relative_rms=rms / speed_rms if speed_rms > 0 else math.inf,
    )


def fit_problems(fit: CalibrationFit, max_duty: float) -> list[str]:
    """Reasons not to trust `fit`; empty when it is good enough to publish."""
    problems: list[str] = []
    if fit.offset_rms_m > MAX_OFFSET_RMS_M:
        problems.append(
            f"phone offset residual {fit.offset_rms_m * 1000:.1f} mm exceeds "
            f"{MAX_OFFSET_RMS_M * 1000:.0f} mm"
        )
    if fit.yaw_spread_rad > MAX_YAW_SPREAD_RAD:
        problems.append(
            f"phone heading varies {math.degrees(fit.yaw_spread_rad):.1f} deg between runs "
            f"(limit {math.degrees(MAX_YAW_SPREAD_RAD):.1f})"
        )
    drive = fit.drive
    if drive.relative_rms > MAX_RELATIVE_RMS:
        problems.append(
            f"wheel speed residual {drive.relative_rms:.0%} exceeds {MAX_RELATIVE_RMS:.0%}"
        )
    low, high = TRACK_WIDTH_RANGE_M
    if not low <= drive.track_width_m <= high:
        problems.append(f"track width {drive.track_width_m:.3f} m is outside [{low}, {high}]")
    for name, wheel in (("left", drive.left), ("right", drive.right)):
        low, high = MPS_PER_DUTY_RANGE
        if not low <= wheel.mps_per_duty <= high:
            problems.append(
                f"{name} speed {wheel.mps_per_duty:.2f} m/s at full duty is implausible"
            )
        if not -DEADBAND_TOLERANCE <= wheel.deadband < max_duty:
            problems.append(f"{name} deadband {wheel.deadband:.3f} is outside [0, max_duty)")
    return problems


def describe(fit: CalibrationFit) -> str:
    return (
        f"wheel speed residual {fit.drive.rms_mps * 1000:.1f} mm/s "
        f"({fit.drive.relative_rms:.1%}), phone offset residual "
        f"{fit.offset_rms_m * 1000:.1f} mm, heading spread "
        f"{math.degrees(fit.yaw_spread_rad):.1f} deg"
    )


def _refine(segments: Sequence[Segment], mount: Mount) -> CalibrationFit:
    yaw, yaw_spread = fit_mount_yaw([s for s in segments if s.is_straight], mount)
    forward, offset_rms = fit_phone_forward([s for s in segments if s.is_spin], yaw)
    drive = fit_drive([measure_motion(segment, yaw) for segment in segments])
    return CalibrationFit(
        drive=drive,
        mount=Mount(forward_m=forward, left_m=drive.phone_left_m, yaw_rad=yaw),
        offset_rms_m=offset_rms,
        yaw_spread_rad=yaw_spread,
    )


def _wheel(slope: float, offset: float) -> WheelFit:
    # slope * (|d| - deadband) == mps_per_duty * (|d| - deadband) / (1 - deadband)
    deadband = offset / slope if slope != 0 else math.nan
    return WheelFit(mps_per_duty=slope * (1 - deadband), deadband=deadband)


def _sweep(samples: Sequence[Sample]) -> float:
    headings = unwrapped_headings(samples)
    return headings[-1] - headings[0]


def _sum_of_squares(
    rows: Sequence[Sequence[float]], rhs: Sequence[float], solution: Sequence[float]
) -> float:
    return sum(
        (sum(a * x for a, x in zip(row, solution, strict=True)) - b) ** 2
        for row, b in zip(rows, rhs, strict=True)
    )


def _axle_midpoint(sample: Sample, mount: Mount) -> tuple[float, float]:
    dx, dy = rotate(mount.forward_m, mount.left_m, sample.heading_rad - mount.yaw_rad)
    return sample.x_m - dx, sample.y_m - dy
