import { useEffect, useState, useSyncExternalStore } from "react";

import { InferenceBackend } from "../../gen/proto/jbot/v1/perception_pb";
import { topics, useTopicListener, useTopicSelector } from "../../sync";
import { CameraPicture } from "./cameraPicture";

function subscribeToVisibility(onChange: () => void) {
  document.addEventListener("visibilitychange", onChange);
  return () => document.removeEventListener("visibilitychange", onChange);
}

export function usePageVisible(): boolean {
  return useSyncExternalStore(subscribeToVisibility, () => document.visibilityState === "visible");
}

export function useCameraPicture(isShown: boolean) {
  const [picture] = useState(() => new CameraPicture());
  const isRemote = useTopicSelector(
    topics.perceptionConfig,
    (config) => config?.backend === InferenceBackend.REMOTE,
  );
  const isPageVisible = usePageVisible();
  const isActive = isShown && isPageVisible && isRemote;
  useEffect(() => {
    picture.setActive(isActive);
    return () => picture.setActive(false);
  }, [picture, isActive]);
  useTopicListener(topics.cameraFrame, (frame) => picture.offer(frame), {
    isSubscribed: isActive,
  });
  return { picture, isActive };
}
