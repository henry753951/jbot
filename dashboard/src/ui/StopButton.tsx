import { useEffect, useEffectEvent, useState, useTransition } from "react";
import type { SVGProps } from "react";
import { AlertDialog } from "@astryxdesign/core/AlertDialog";
import { Button } from "@astryxdesign/core/Button";
import { Icon } from "@astryxdesign/core/Icon";
import { useToast } from "@astryxdesign/core/Toast";
import { Square } from "lucide-react";

import { topics, useCall, useConnectionState, usePublish, useTopic } from "../sync";
import { estopDescription, isEstopped } from "./control";
import { engageEstop, isStopShortcut, releaseEstop } from "./estop";
import { usePresence } from "./presence";
import styles from "./StopButton.module.css";

function StopSign(props: SVGProps<SVGSVGElement>) {
  return <Square {...props} fill="currentColor" />;
}

function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

/**
 * The e-stop. Stop robot zeroes the drive and latches the robot's e-stop,
 * which also cancels a calibration; Escape does the same from anywhere but a
 * text field. While latched it reads E-stopped and releasing takes a confirm.
 */
export function StopButton() {
  const connection = useConnectionState();
  const control = useTopic(topics.controlState);
  const publishDrive = usePublish(topics.driveCommand);
  const callEstop = useCall(topics.controlEstop);
  const isRobotOnline = usePresence().robot !== undefined;
  const showToast = useToast();
  const [isConfirming, setIsConfirming] = useState(false);
  const [isReleasing, startRelease] = useTransition();
  const isConnected = connection === "connected";
  const isLatched = isConnected && control !== undefined && isEstopped(control);
  // Released elsewhere (the phone, another dashboard) while the confirm was
  // open: drop it, or the next e-stop would open it unasked.
  if (!isLatched && isConfirming) setIsConfirming(false);

  async function stop() {
    try {
      await engageEstop({ publishDrive, callEstop });
    } catch (error) {
      showToast({
        type: "error",
        body: isRobotOnline
          ? `Motors zeroed, but the e-stop did not latch: ${errorMessage(error)}`
          : "The robot is offline, so the e-stop did not latch. Its watchdog keeps the motors stopped.",
        uniqueID: "estop-failed",
      });
    }
  }

  const stopFromShortcut = useEffectEvent((event: KeyboardEvent) => {
    if (!isConnected || isLatched || !isStopShortcut(event)) return;
    void stop();
  });
  useEffect(() => {
    const handleKey = (event: KeyboardEvent) => stopFromShortcut(event);
    window.addEventListener("keydown", handleKey);
    return () => window.removeEventListener("keydown", handleKey);
  }, []);

  function release() {
    startRelease(async () => {
      try {
        await releaseEstop({ callEstop });
        setIsConfirming(false);
      } catch (error) {
        showToast({
          type: "error",
          body: `The e-stop is still engaged: ${errorMessage(error)}`,
          uniqueID: "release-failed",
        });
      }
    });
  }

  if (isLatched) {
    return (
      <>
        <Button
          label="Release e-stop"
          icon={<Icon icon={StopSign} />}
          onClick={() => setIsConfirming(true)}
          tooltip={`E-stop engaged. ${estopDescription(control)}`}
          className={styles.latched}
        >
          <span className={styles.state}>E-stopped</span>
          <span className={styles.release}>Release</span>
        </Button>
        <AlertDialog
          isOpen={isConfirming}
          onOpenChange={setIsConfirming}
          title="Release the e-stop?"
          description={`${estopDescription(control)} Releasing returns the robot to Manual, and drive commands from the dashboard and the phone move it again.`}
          actionLabel="Release e-stop"
          actionVariant="primary"
          isActionLoading={isReleasing}
          onAction={release}
        />
      </>
    );
  }

  return (
    <Button
      label="Stop robot"
      variant="destructive"
      icon={<Icon icon={StopSign} />}
      clickAction={stop}
      isDisabled={!isConnected}
      tooltip={
        isConnected
          ? "Zero the motors and latch the e-stop, which cancels any calibration. Shortcut: Esc"
          : "Not connected to the hub. The robot's watchdog stops the motors on its own."
      }
      className={styles.stop}
    />
  );
}
