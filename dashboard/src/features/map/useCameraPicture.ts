import { useEffect, useState, useSyncExternalStore } from "react";

import { InferenceBackend } from "../../gen/proto/jbot/v1/perception_pb";
import { topics, useTopicListener, useTopicSelector } from "../../sync";
import { CameraPicture } from "./cameraPicture";

function subscribeToVisibility(onChange: () => void) {
  document.addEventListener("visibilitychange", onChange);
  return () => document.removeEventListener("visibilitychange", onChange);
}

function usePageVisible(): boolean {
  return useSyncExternalStore(subscribeToVisibility, () => document.visibilityState === "visible");
}

/**
 * The phone's camera picture, decoded while `isShown` and the tab is in the
 * foreground; otherwise frames are dropped on arrival. The phone publishes
 * frames only for server-side detection, so the hub is asked for them only
 * then (as `useCameraFov` does); once asked it keeps sending for the
 * connection, since the protocol cannot unsubscribe.
 */
export function useCameraPicture(isShown: boolean): CameraPicture {
  const [picture] = useState(() => new CameraPicture());
  const isRemote = useTopicSelector(
    topics.perceptionConfig,
    (config) => config?.backend === InferenceBackend.REMOTE,
  );
  const isPageVisible = usePageVisible();
  const isActive = isShown && isPageVisible;
  useEffect(() => {
    picture.setActive(isActive);
    return () => picture.setActive(false);
  }, [picture, isActive]);
  useTopicListener(topics.cameraFrame, (frame) => picture.offer(frame), {
    isSubscribed: isShown && isRemote,
  });
  return picture;
}
