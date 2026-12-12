import { lazy, Suspense, useMemo, useRef, useState } from "react";
import { Card } from "@astryxdesign/core/Card";
import { EmptyState } from "@astryxdesign/core/EmptyState";
import { Skeleton } from "@astryxdesign/core/Skeleton";
import { VisuallyHidden } from "@astryxdesign/core/VisuallyHidden";

import { topics, useTopic, useTopicSelector } from "../../sync";
import { Panel } from "../../ui/Panel";
import { CameraCard } from "./CameraCard";
import type { CameraView } from "./framing";
import { SceneControls } from "./SceneControls";
import type { PickerOverlay } from "./ScenePicker";
import { TrackingStatus } from "./TrackingStatus";
import { useCameraFov } from "./useCameraFov";
import { useCameraPicture } from "./useCameraPicture";
import styles from "./MapView.module.css";

// three.js is most of the bundle; loading it separately lets the controls
// become usable before the 3D view is ready.
const RoomCanvas = lazy(() =>
  import("./RoomCanvas").then(({ RoomCanvas }) => ({ default: RoomCanvas })),
);

export function MapView() {
  const map = useTopic(topics.spatialRoomMap);
  const hasPose = useTopicSelector(
    topics.spatialPhonePose,
    (sample) => sample?.pose?.position !== undefined && sample.pose.orientation !== undefined,
  );
  const [follow, setFollow] = useState(false);
  const [view, setView] = useState<CameraView>("orbit");
  // The footprint is a plan-view aid: on by default from above, off in perspective.
  const [footprint, setFootprint] = useState<Record<CameraView, boolean>>({
    top: true,
    orbit: false,
  });
  const showFootprint = footprint[view];
  const [showPicture, setShowPicture] = useState(true);
  const picture = useCameraPicture(showPicture);
  const [resetKey, setResetKey] = useState(0);
  const { fov, isDefault } = useCameraFov();
  const tooltip = useRef<HTMLDivElement>(null);
  const announcer = useRef<HTMLSpanElement>(null);
  const keyboardRoot = useRef<HTMLDivElement>(null);
  const overlay = useMemo<PickerOverlay>(() => ({ tooltip, announcer, keyboardRoot }), []);

  return (
    <Panel
      title={map === undefined || map.name === "" ? "Room" : map.name}
      status={<TrackingStatus />}
    >
      <div className={styles.viewport}>
        <div
          ref={keyboardRoot}
          className={styles.scene}
          tabIndex={0}
          role="group"
          aria-roledescription="3D view"
          aria-label="Room, robot and phone camera. Drag to orbit or pan, scroll or pinch to zoom, hover or tap to name things, or use the arrow keys to step through them."
        >
          <Suspense fallback={<Skeleton radius="none" />}>
            <RoomCanvas
              map={map}
              view={view}
              follow={follow}
              resetKey={resetKey}
              showFootprint={showFootprint}
              fov={fov}
              isDefaultFov={isDefault}
              overlay={overlay}
              picture={picture}
            />
          </Suspense>
        </div>
        <div ref={tooltip} className={styles.tooltip} hidden aria-hidden />
        <VisuallyHidden>
          <span ref={announcer} role="status" />
        </VisuallyHidden>
        <div className={styles.controls}>
          <SceneControls
            view={view}
            onView={setView}
            follow={follow}
            onFollow={setFollow}
            canFollow={hasPose}
            showFootprint={showFootprint}
            onShowFootprint={(show) => setFootprint({ ...footprint, [view]: show })}
            showPicture={showPicture}
            onShowPicture={setShowPicture}
            onReset={() => {
              setFollow(false);
              setResetKey((key) => key + 1);
            }}
          />
        </div>
        {showPicture && <CameraCard picture={picture} />}
        {map === undefined && (
          <div className={styles.notice}>
            <Card elevation="low" padding={3}>
              <EmptyState
                isCompact
                title="No room map yet"
                description="Scan the room in the phone app. Until then the robot is drawn on an empty floor."
              />
            </Card>
          </div>
        )}
      </div>
    </Panel>
  );
}
