"""Passive wheel response estimates from steady forward motion and tracked poses."""

import math
from collections import deque
from statistics import median

from jbot.v1.calibration_pb2 import DriveObservation
from jbot.v1.drive_pb2 import DriveParams, DriveState
from jbot.v1.spatial_pb2 import TRACKING_STATE_TRACKING, PhoneMount, PhonePose
from jbot_robot.calibration.geometry import Sample, floor_sample, rotate, wrap
from jbot_robot.drive.controller import MAX_TRIM
from jbot_robot.drive.kinematics import wheel_speed


class WheelObserver:
    """Robust local comparison, never a writer of motor commands or drive parameters."""

    def __init__(self) -> None:
        self._recent: deque[tuple[float, float, float]] = deque(maxlen=9)
        self._start: Sample | None = None
        self._last: Sample | None = None
        self._settled = 0.0
        self._speed = (0.0, 0.0)
        self._expected = (0.0, 0.0)
        self._room = ""
        self._captured_ns: int | None = None

    @property
    def sampling(self) -> bool:
        return self._start is not None

    def observe(
        self,
        pose: PhonePose,
        drive: DriveState | None,
        params: DriveParams | None,
        mount: PhoneMount | None,
        now_ns: int,
    ) -> DriveObservation | None:
        discontinuity = self._captured_ns is not None and (
            not 0 < pose.captured_at_unix_ns - self._captured_ns <= 150_000_000
            or self._room != pose.room_id
        )
        self._captured_ns = pose.captured_at_unix_ns
        self._room = pose.room_id
        if pose.tracking != TRACKING_STATE_TRACKING or discontinuity:
            self._last = None
            self._start = None
            if self._recent:
                self._recent.clear()
                return DriveObservation()
            return None
        sample = floor_sample(pose)
        q = pose.pose.orientation
        if (
            drive is None
            or drive.timed_out
            or params is None
            or mount is None
            or sample is None
            or not 0.99 <= math.hypot(q.x, q.y, q.z, q.w) <= 1.01
            or not pose.pose.HasField("position")
            or abs(now_ns - pose.captured_at_unix_ns) > 150_000_000
            or not (params.left_mps_per_duty > 0 and params.right_mps_per_duty > 0)
            or not 0 <= params.left_deadband < 1
            or not 0 <= params.right_deadband < 1
            or not 0 < params.track_width_m < 2
            or not all(
                map(
                    math.isfinite,
                    (
                        mount.forward_m,
                        mount.left_m,
                        mount.yaw_rad,
                        sample.x_m,
                        sample.y_m,
                        sample.heading_rad,
                    ),
                )
            )
        ):
            self._start = None
            return None
        left = wheel_speed(drive.applied.left, params.left_mps_per_duty, params.left_deadband)
        right = wheel_speed(drive.applied.right, params.right_mps_per_duty, params.right_deadband)
        if not (
            max(left, right) <= 2
            and max(left, right) >= 0.07 - 1e-6
            and min(left, right) >= 0.07 * (1 - (MAX_TRIM if params.adaptive_trim else 0)) - 1e-6
            and abs(left - right) <= max(0.015, 0.045 * max(left, right))
        ):
            self._start = None
            return None
        heading = sample.heading_rad - mount.yaw_rad
        dx, dy = rotate(mount.forward_m, mount.left_m, heading)
        s = Sample(sample.t_s, sample.x_m - dx, sample.y_m - dy, heading)
        previous = self._last
        self._last = s
        gap = s.t_s - previous.t_s if previous else 0
        if (
            self._start is None
            or previous is None
            or not 0 < gap <= 0.15
            or max(abs(left - self._speed[0]), abs(right - self._speed[1])) > 0.005
        ):
            self._start = s
            self._settled = s.t_s + 0.3
            self._speed = (left, right)
            self._expected = (0.0, 0.0)
            return None
        # Endpoint checks alone miss a pose jump or a slide that reverses mid-window.
        step = math.hypot(s.x_m - previous.x_m, s.y_m - previous.y_m)
        if (
            step > 1.5 * max(left, right) * gap + 0.015
            or abs(wrap(heading - previous.heading_rad)) > 0.12
        ):
            self._start = None
            return None
        if s.t_s < self._settled:
            self._start = s
            return None
        first = self._start
        dt = s.t_s - first.t_s
        angle = wrap(s.heading_rad - first.heading_rad)
        forward, lateral = rotate(
            s.x_m - first.x_m, s.y_m - first.y_m, -first.heading_rad - angle / 2
        )
        if abs(angle) > 0.45 or abs(lateral) > 0.02:
            self._start = None
            return None
        # Small adjustments can stay inside the steady-speed tolerance. Compare with
        # the distance predicted from actual applied duty throughout this window.
        self._expected = (self._expected[0] + left * gap, self._expected[1] + right * gap)
        if dt < 0.8:
            return None
        self._start = s
        if forward < 0.05:
            self._start = None
            return None
        if abs(angle) > 1e-5:
            forward *= angle / (2 * math.sin(angle / 2))
        turn = angle * params.track_width_m / 2
        a, b = (forward - turn) / self._expected[0], (forward + turn) / self._expected[1]
        self._expected = (0.0, 0.0)
        self._speed = (left, right)
        if not (0.5 < a < 1.5 and 0.5 < b < 1.5):
            self._start = None
            return None
        while self._recent and s.t_s - self._recent[0][0] > 30:
            self._recent.popleft()
        # A large step in response can leave the rolling MAD near zero for several windows.
        # Start a new evidence set rather than carry a confident old estimate over a floor change.
        if (
            self._recent
            and max(
                abs(a - median(row[1] for row in self._recent)),
                abs(b - median(row[2] for row in self._recent)),
            )
            > 0.14
        ):
            self._recent.clear()
        self._recent.append((s.t_s, a, b))
        l_med = median(row[1] for row in self._recent)
        r_med = median(row[2] for row in self._recent)
        spread = max(
            median(abs(row[1] - l_med) for row in self._recent),
            median(abs(row[2] - r_med) for row in self._recent),
        )
        result = DriveObservation(
            windows=len(self._recent),
            left_ratio=l_med,
            right_ratio=r_med,
            spread=spread,
            captured_at_unix_ns=pose.captured_at_unix_ns,
        )
        if len(self._recent) < 5 or spread > 0.04:
            return result
        diff = l_med - r_med
        result.check_calibration = max(abs(l_med - 1), abs(r_med - 1), abs(diff)) >= 0.08
        if result.check_calibration or not params.adaptive_trim or spread > 0.02:
            return result
        # The last three windows must independently agree with the median. This also
        # freezes compensation immediately on a change of side or a large new residual.
        direction = math.copysign(1, diff)
        if abs(diff) >= 0.02 and all(
            0.02 <= direction * (left_ratio - right_ratio) < 0.08
            and max(abs(left_ratio - 1), abs(right_ratio - 1)) < 0.08
            for _, left_ratio, right_ratio in list(self._recent)[-3:]
        ):
            trim = min(MAX_TRIM, abs(diff) / max(l_med, r_med))
            if diff > 0:
                result.left_trim = trim
            else:
                result.right_trim = trim
        return result
