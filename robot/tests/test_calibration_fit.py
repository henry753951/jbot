import math
import random

import pytest

from jbot.v1.common_pb2 import Pose, Quaternion, Vector3
from jbot.v1.spatial_pb2 import PhonePose
from jbot_robot.calibration.fit import (
    FitError,
    Mount,
    Segment,
    fit_calibration,
    fit_phone_forward,
    fit_problems,
)
from jbot_robot.calibration.geometry import Sample, floor_sample
from jbot_robot.drive import wheel_speed

LEFT = (0.40, 0.15)
RIGHT = (0.47, 0.08)
TRACK = 0.11
MOUNT = Mount(forward_m=0.06, left_m=-0.025, yaw_rad=-0.12)
RATE_HZ = 60


def record(
    left: float,
    right: float,
    rng: random.Random,
    noise_m: float = 0.0015,
    noise_rad: float = 0.003,
    duration_s: float = 0.8,
) -> Segment:
    """Phone samples of the true robot driving at constant duty from a random pose."""
    v_left = wheel_speed(left, *LEFT)
    v_right = wheel_speed(right, *RIGHT)
    linear = (v_left + v_right) / 2
    angular = (v_right - v_left) / TRACK
    x, y, heading = rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-math.pi, math.pi)
    samples: list[Sample] = []
    dt = 1 / RATE_HZ
    for i in range(int(duration_s * RATE_HZ)):
        cos, sin = math.cos(heading), math.sin(heading)
        samples.append(
            Sample(
                t_s=1000 + i * dt,
                x_m=x + cos * MOUNT.forward_m - sin * MOUNT.left_m + rng.gauss(0, noise_m),
                y_m=y + sin * MOUNT.forward_m + cos * MOUNT.left_m + rng.gauss(0, noise_m),
                heading_rad=heading + MOUNT.yaw_rad + rng.gauss(0, noise_rad),
            )
        )
        turned = angular * dt
        chord = linear * dt if turned == 0 else 2 * linear / angular * math.sin(turned / 2)
        x += chord * math.cos(heading + turned / 2)
        y += chord * math.sin(heading + turned / 2)
        heading += turned
    return Segment(left, right, samples)


def synthetic_motions(rng: random.Random, **noise: float) -> list[Segment]:
    segments: list[Segment] = []
    for duty in (0.2, 0.26, 0.32):
        for sign in (1, -1):
            segments.append(record(sign * duty, 0.0, rng, **noise))
            segments.append(record(0.0, sign * duty, rng, **noise))
    for duty in (0.25, 0.37, 0.5):
        segments += [
            record(duty, duty, rng, **noise),
            record(-duty, -duty, rng, **noise),
            record(-duty, duty, rng, **noise),
            record(duty, -duty, rng, **noise),
        ]
    return segments


def test_recovers_drive_and_mount_from_noisy_motions() -> None:
    fit = fit_calibration(synthetic_motions(random.Random(1)))

    assert fit.drive.left.mps_per_duty == pytest.approx(LEFT[0], rel=0.03)
    assert fit.drive.right.mps_per_duty == pytest.approx(RIGHT[0], rel=0.03)
    assert fit.drive.left.deadband == pytest.approx(LEFT[1], abs=0.01)
    assert fit.drive.right.deadband == pytest.approx(RIGHT[1], abs=0.01)
    assert fit.drive.track_width_m == pytest.approx(TRACK, rel=0.03)
    assert fit.mount.forward_m == pytest.approx(MOUNT.forward_m, abs=0.003)
    assert fit.mount.left_m == pytest.approx(MOUNT.left_m, abs=0.003)
    assert fit.mount.yaw_rad == pytest.approx(MOUNT.yaw_rad, abs=0.01)
    assert fit_problems(fit, max_duty=0.5) == []


def test_without_noise_the_fit_is_exact_up_to_sampling() -> None:
    fit = fit_calibration(synthetic_motions(random.Random(2), noise_m=0.0, noise_rad=0.0))

    assert fit.drive.relative_rms < 1e-4
    assert fit.offset_rms_m < 1e-6
    assert fit.drive.left.deadband == pytest.approx(LEFT[1], abs=1e-4)
    assert fit.drive.right.mps_per_duty == pytest.approx(RIGHT[0], abs=1e-4)
    assert fit.mount.left_m == pytest.approx(MOUNT.left_m, abs=1e-4)
    assert fit.mount.yaw_rad == pytest.approx(MOUNT.yaw_rad, abs=1e-4)


def test_spins_locate_the_phone_ahead_of_the_axle_whatever_point_they_turn_about() -> None:
    rng = random.Random(3)
    spins = [
        record(sign * duty, -sign * duty, rng, 0, 0) for duty in (0.3, 0.5) for sign in (1, -1)
    ]

    forward, rms = fit_phone_forward(spins, MOUNT.yaw_rad)

    assert forward == pytest.approx(MOUNT.forward_m, abs=1e-9)
    assert rms < 1e-9


def test_noisy_tracking_is_reported_as_a_poor_fit() -> None:
    fit = fit_calibration(synthetic_motions(random.Random(4), noise_m=0.02, noise_rad=0.05))

    problems = fit_problems(fit, max_duty=0.5)

    assert any("phone offset residual" in problem for problem in problems)


def test_motions_without_spins_cannot_locate_the_phone() -> None:
    rng = random.Random(5)
    straights = [record(0.3, 0.3, rng), record(-0.3, -0.3, rng)]

    with pytest.raises(FitError, match="spins"):
        fit_calibration(straights)


def test_floor_samples_use_the_camera_view_direction() -> None:
    def pose(angle_about_y: float, axis: tuple[float, float, float] = (0, 1, 0)) -> PhonePose:
        s = math.sin(angle_about_y / 2)
        orientation = Quaternion(
            x=axis[0] * s, y=axis[1] * s, z=axis[2] * s, w=math.cos(angle_about_y / 2)
        )
        position = Vector3(x=1.0, y=0.2, z=-2.0)
        return PhonePose(
            pose=Pose(position=position, orientation=orientation), captured_at_unix_ns=3_500_000_000
        )

    # ARKit's default camera looks along room -Z, which is floor +y.
    sample = floor_sample(pose(0.0))
    assert sample is not None
    assert (sample.t_s, sample.x_m, sample.y_m) == pytest.approx((3.5, 1.0, 2.0))
    assert sample.heading_rad == pytest.approx(math.pi / 2)

    turned_left = floor_sample(pose(0.3))
    assert turned_left is not None
    assert turned_left.heading_rad == pytest.approx(math.pi / 2 + 0.3)

    assert floor_sample(pose(-math.pi / 2, axis=(1, 0, 0))) is None
