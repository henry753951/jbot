import { useCallback, useSyncExternalStore } from "react";
import { Text } from "@astryxdesign/core/Text";

import { unixNsToMs, useHubClock } from "../../sync";
import { formatCountdown, secondsUntil } from "./startCountdown";

const TICK_MS = 200;

/** Seconds until `startAtMs` in hub time, re-rendering only when the whole second changes. */
function useSecondsUntil(startAtMs: number): number | undefined {
  const clock = useHubClock();
  const subscribe = useCallback((onTick: () => void) => {
    const timer = setInterval(onTick, TICK_MS);
    return () => clearInterval(timer);
  }, []);
  return useSyncExternalStore(subscribe, () =>
    clock === undefined ? undefined : secondsUntil(startAtMs, clock.now()),
  );
}

/** Live countdown to a start time on the hub clock. */
export function Countdown({ startAtUnixNs }: { startAtUnixNs: bigint }) {
  const seconds = useSecondsUntil(unixNsToMs(startAtUnixNs));
  return (
    <Text type="large" weight="semibold" role="timer">
      {seconds === undefined
        ? "Waiting for the hub clock"
        : seconds > 0
          ? `Starts in ${formatCountdown(seconds)}`
          : "Starting"}
    </Text>
  );
}
