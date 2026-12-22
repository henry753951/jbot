import { useEffect, useRef, useState } from "react";
import { ControlMode } from "../gen/proto/jbot/v1/control_pb";
import type { ControlState } from "../gen/proto/jbot/v1/control_pb";
import { topics, useTopic, useTopicListener } from "../sync";
import { usePresence } from "../ui/presence";
import type { PresenceSummary } from "../ui/presence";
import { StatusLabel } from "../ui/StatusLabel";
import { isDirection, robotActivity, wheelAction } from "./activity";

export function RobotActivity() {
  const presence = usePresence();
  const control = useTopic(topics.controlState);
  if (!presence.robot) return <StatusLabel label={presence.label} tone="neutral" />;
  // Wheel output belongs to the current session and controller only.
  return (
    <LiveActivity
      key={`${String(presence.robot.connectedAtUnixNs)}/${String(control?.mode)}`}
      presence={presence}
      control={control}
    />
  );
}

function LiveActivity({
  presence,
  control,
}: {
  presence: PresenceSummary;
  control: ControlState | undefined;
}) {
  const calibration = useTopic(topics.calibrationStatus);
  const [action, setAction] = useState<ReturnType<typeof wheelAction>>();
  const timer = useRef<number | undefined>(undefined);
  useEffect(() => () => window.clearTimeout(timer.current), []);
  // A dropped final zero must not leave a moving label up indefinitely.
  useTopicListener(
    topics.driveState,
    (state) => {
      const next = wheelAction(state);
      setAction(next);
      window.clearTimeout(timer.current);
      if (isDirection(next))
        timer.current = window.setTimeout(() => setAction("No wheel data"), 1000);
    },
    {
      isSubscribed:
        control?.mode === ControlMode.MANUAL || control?.mode === ControlMode.AUTONOMOUS,
      replayLatest: false,
    },
  );
  return <StatusLabel {...robotActivity(presence, control, calibration, action)} />;
}
