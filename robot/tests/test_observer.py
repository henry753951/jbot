import random
from dataclasses import replace

import pytest

from jbot.v1.drive_pb2 import DriveParams, DriveState, Twist, WheelDuty
from jbot.v1.spatial_pb2 import (
    TRACKING_STATE_LIMITED,
    TRACKING_STATE_TRACKING,
    PhoneMount,
    PhonePose,
)
from jbot_robot.calibration.observer import WheelObserver
from jbot_robot.drive import DEFAULT_PARAMS, twist_to_duty
from jbot_robot.sim.plant import HIDDEN_DRIVE, Plant


def test_response_tracks_changed_wheel_gain_without_learning_a_stop() -> None:
    observer = WheelObserver()
    model = replace(
        HIDDEN_DRIVE,
        left_deadband=0.1,
        right_deadband=0.1,
        left_mps_per_duty=0.45,
        right_mps_per_duty=0.5,
        track_width_m=0.12,
    )
    plant = Plant(model, random.Random(2))
    drive = DriveState(applied=WheelDuty(left=0.4, right=0.4))
    mount = PhoneMount(forward_m=0.05, left_m=0.02, yaw_rad=0.06)
    estimates = []
    for i in range(360):
        plant.advance(1 / 30, 0.4, 0.4)
        if i == 180:
            plant = Plant(replace(model, left_mps_per_duty=0.5), random.Random(3))
        ns = int(i * 1e9 / 30)
        pose = PhonePose(
            pose=plant.phone_pose(), tracking=TRACKING_STATE_TRACKING, captured_at_unix_ns=ns
        )
        result = observer.observe(pose, drive, DEFAULT_PARAMS, mount, ns)
        if result:
            estimates.append(result)
    assert not estimates[3].check_calibration
    assert estimates[4].check_calibration
    assert estimates[4].left_trim == estimates[4].right_trim == 0
    assert estimates[4].left_ratio == pytest.approx(0.9, abs=0.035)
    assert estimates[4].right_ratio == pytest.approx(1, abs=0.035)
    assert not estimates[-1].check_calibration
    assert estimates[-1].windows == 9
    assert estimates[-1].left_ratio == pytest.approx(1, abs=0.035)
    # A stale frame ends the unfinished motion window. The subsequent stationary
    # frames must never produce a new gain estimate even with drive still requested.
    stale = PhonePose(
        pose=plant.phone_pose(),
        tracking=TRACKING_STATE_TRACKING,
        captured_at_unix_ns=12_000_000_000,
    )
    assert observer.observe(stale, drive, DEFAULT_PARAMS, mount, 13_000_000_000) is None
    for i in range(1, 80):
        ns = int((360 + i) * 1e9 / 30)
        pose = PhonePose(
            pose=plant.phone_pose(), tracking=TRACKING_STATE_TRACKING, captured_at_unix_ns=ns
        )
        assert observer.observe(pose, drive, DEFAULT_PARAMS, mount, ns) is None


def _forward_pose(i: int) -> PhonePose:
    pose = PhonePose(tracking=TRACKING_STATE_TRACKING, captured_at_unix_ns=i * 50_000_000)
    pose.pose.orientation.w = 1
    pose.pose.position.z = -i * 0.05 / 6
    return pose


@pytest.mark.parametrize("fault", ["slide", "jump", "orientation", "timeout", "stale", "nan"])
def test_rejects_interrupted_window_even_if_endpoints_agree(fault: str) -> None:
    observer = WheelObserver()
    drive = DriveState(applied=WheelDuty(left=0.4, right=0.4))
    for i in range(1, 29):
        pose = _forward_pose(i)
        now = pose.captured_at_unix_ns
        drive.timed_out = False
        if fault == "slide":
            pose.pose.position.x = max(0, 5 - abs(i - 14)) * 0.006
        if i == 14:
            if fault == "jump":
                pose.pose.position.z -= 0.05
            elif fault == "orientation":
                pose.pose.orientation.w = 0
            elif fault == "timeout":
                drive.timed_out = True
            elif fault == "stale":
                now += 200_000_000
            elif fault == "nan":
                pose.pose.position.x = float("nan")
        assert observer.observe(pose, drive, DEFAULT_PARAMS, PhoneMount(), now) is None


def test_tracking_loss_clears_retained_estimate_once_and_restarts_sampling() -> None:
    observer = WheelObserver()
    drive = DriveState(applied=WheelDuty(left=0.4, right=0.4))
    results = []
    for i in range(1, 90):
        pose = _forward_pose(i)
        if 56 <= i <= 60:
            pose.tracking = TRACKING_STATE_LIMITED
        result = observer.observe(
            pose, drive, DEFAULT_PARAMS, PhoneMount(), pose.captured_at_unix_ns
        )
        if result is not None:
            results.append(result)
    assert [result.windows for result in results] == [1, 2, 3, 0, 1]
    assert results[-1].left_ratio == pytest.approx(1)
    assert results[-1].right_ratio == pytest.approx(1)


def test_old_floor_samples_expire_after_a_pause() -> None:
    observer = WheelObserver()
    drive = DriveState(applied=WheelDuty(left=0.4, right=0.4))
    for start in (1, 800):
        results = []
        for i in range(start, start + 30):
            pose = _forward_pose(i)
            result = observer.observe(
                pose, drive, DEFAULT_PARAMS, PhoneMount(), pose.captured_at_unix_ns
            )
            if result is not None:
                results.append(result)
        assert [result.windows for result in results] == ([1] if start == 1 else [0, 1])


class ExactPose(random.Random):
    def gauss(self, mu: float = 0, sigma: float = 1) -> float:
        return mu


@pytest.mark.parametrize("speed", [0.07, 0.075, 0.10, 0.20])
def test_repeated_straight_trim_remains_stable_at_low_speed(speed: float) -> None:
    model = replace(
        HIDDEN_DRIVE,
        left_deadband=0.1,
        right_deadband=0.1,
        left_mps_per_duty=0.515,
        right_mps_per_duty=0.5,
        track_width_m=0.12,
    )
    plant = Plant(model, ExactPose(5))
    params = DriveParams()
    params.CopyFrom(DEFAULT_PARAMS)
    params.adaptive_trim = True
    nominal = twist_to_duty(Twist(linear_mps=speed), params)
    mount = PhoneMount(
        forward_m=model.mount_forward_m, left_m=model.mount_left_m, yaw_rad=model.mount_yaw_rad
    )
    observer = WheelObserver()
    state = DriveState(applied=nominal)
    trims = []
    for i in range(320):
        plant.advance(0.05, state.applied.left, state.applied.right)
        ns = i * 50_000_000
        pose = PhonePose(
            pose=plant.phone_pose(), tracking=TRACKING_STATE_TRACKING, captured_at_unix_ns=ns
        )
        reading = observer.observe(pose, state, params, mount, ns)
        if reading is None or reading.windows < 5:
            continue
        trims.append(reading.left_trim)
        state.applied.left = nominal.left - reading.left_trim * (
            nominal.left - params.left_deadband
        )
        assert reading.right_trim == 0
    assert len(trims) >= 10
    assert trims == pytest.approx([1 - 1 / 1.03] * len(trims), abs=0.001)


@pytest.mark.parametrize("fault", ["time_gap", "duplicate", "backwards", "room"])
def test_pose_discontinuity_withdraws_estimate_and_requires_new_evidence(fault: str) -> None:
    observer = WheelObserver()
    drive = DriveState(applied=WheelDuty(left=0.4, right=0.4))
    results = []
    index = 0
    for i in range(130):
        index += {"time_gap": 4, "duplicate": 0, "backwards": -1}.get(fault, 1) if i == 100 else 1
        pose = _forward_pose(index)
        pose.room_id = "new" if fault == "room" and i >= 100 else "original"
        result = observer.observe(
            pose, drive, DEFAULT_PARAMS, PhoneMount(), pose.captured_at_unix_ns
        )
        if result is not None:
            results.append(result.windows)
    assert results[-3:] == [5, 0, 1]
