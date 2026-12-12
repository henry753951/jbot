"""Development stand-ins for the phone, talking to the hub only as `jbot_client` clients and
never imported by the agent: a simulated robot whose pose is streamed (`jbot-sim-phone`) and a
camera fed from a webcam, video or images (`jbot-sim-camera`)."""

from jbot_robot.sim.phone import SimPhone
from jbot_robot.sim.plant import HIDDEN_DRIVE, Plant, TrueDrive

__all__ = ["HIDDEN_DRIVE", "Plant", "SimPhone", "TrueDrive"]
