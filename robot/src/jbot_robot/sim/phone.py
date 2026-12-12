from jbot.v1.drive_pb2 import DriveState
from jbot.v1.spatial_pb2 import TRACKING_STATE_TRACKING, PhonePose
from jbot_robot.sim.plant import Plant


class SimPhone:
    """What the phone on a simulated robot reports, without any I/O.

    Feed it every `drive/state` and ask it for a pose per camera frame. Times are in the hub
    time base, in ns.
    """

    def __init__(self, plant: Plant) -> None:
        self.plant = plant
        self._duty = (0.0, 0.0)
        self._advanced_at_ns: int | None = None

    def apply(self, state: DriveState) -> None:
        self._duty = (0.0, 0.0) if state.timed_out else (state.applied.left, state.applied.right)

    def pose(self, now_ns: int) -> PhonePose:
        """Advance the plant to `now_ns` under the last applied duty and report its pose."""
        if self._advanced_at_ns is not None:
            self.plant.advance((now_ns - self._advanced_at_ns) / 1e9, *self._duty)
        self._advanced_at_ns = now_ns
        return PhonePose(
            pose=self.plant.phone_pose(),
            tracking=TRACKING_STATE_TRACKING,
            captured_at_unix_ns=now_ns,
        )
