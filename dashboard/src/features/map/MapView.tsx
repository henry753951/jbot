import type { Scan } from "./LiveSurface";
import { cornerRadius } from "./footprint";
import { lazy, Suspense, useMemo, useRef, useState } from "react";
import { Button } from "@astryxdesign/core/Button";
import { NumericField } from "../../ui/NumericField";
import { HStack } from "@astryxdesign/core/HStack";
import { InfoTip } from "@astryxdesign/core/InfoTip";
import { Skeleton } from "@astryxdesign/core/Skeleton";
import { VisuallyHidden } from "@astryxdesign/core/VisuallyHidden";

import { topics, usePublish, useTopic, useTopicSelector } from "../../sync";
import { usePresence } from "../../ui/presence";
import { Panel } from "../../ui/Panel";
import { CameraCard } from "./CameraCard";
import type { CameraView } from "./framing";
import { SceneControls } from "./SceneControls";
import type { PickerOverlay } from "./ScenePicker";
import { TrackingStatus } from "./TrackingStatus";
import { useCameraFov } from "./useCameraFov";
import { useCameraPicture, usePageVisible } from "./useCameraPicture";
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
  const [surfaceLive, setSurfaceLive] = useState(false);
  const [editRoom, setEditRoom] = useState("");
  const undo = useRef<(() => void) | null>(null);
  const [bodyWidth, setBodyWidth] = useState(18);
  const [scan, onScan] = useState<Scan>();

  const [bodyLength, setBodyLength] = useState(24);
  const [margin, setMargin] = useState(5);
  const [busy, setBusy] = useState(false);
  const [notice, report] = useState("");
  const route = useTopic(topics.spatialRoutePreview);
  const publishRoute = usePublish(topics.spatialRoutePreview);
  const editing = !!map?.id && editRoom === map.id;
  const stops = route?.roomId === map?.id ? (route?.waypoints.length ?? 0) : 0;
  const width = stops && route ? Math.round((route.bodyWidthM || 0.18) * 100) : bodyWidth;
  const length = stops && route ? Math.round((route.bodyLengthM || 0.24) * 100) : bodyLength;
  const radius = cornerRadius(width, length);
  const clearance = stops && route ? Math.max(radius, route.clearanceM * 100) : radius + margin;
  const [showSurface, setShowSurface] = useState(false);
  const { phone } = usePresence();
  const visible = usePageVisible();
  const [follow, setFollow] = useState(false);
  const [view, setView] = useState<CameraView>("orbit");
  // The footprint is a plan-view aid: on by default from above, off in perspective.
  const [footprint, setFootprint] = useState<Record<CameraView, boolean>>({
    top: true,
    orbit: false,
  });
  const showFootprint = footprint[view];
  const [showPicture, setShowPicture] = useState(true);
  const { picture, isActive } = useCameraPicture(showPicture);
  const [resetKey, setResetKey] = useState(0);
  const { fov, isDefault } = useCameraFov(isActive);
  const tooltip = useRef<HTMLDivElement>(null);
  const announcer = useRef<HTMLSpanElement>(null);
  const keyboardRoot = useRef<HTMLDivElement>(null);
  const overlay = useMemo<PickerOverlay>(() => ({ tooltip, announcer, keyboardRoot }), []);

  function finishRoute() {
    setEditRoom("");
  }

  return (
    <Panel
      title={map === undefined ? "Open floor" : map.name || "Room"}
      status={
        <HStack align="center" gap={2}>
          <TrackingStatus />
          {map === undefined && (
            <InfoTip
              label="How to add a room"
              content="Scan a room in the phone app to see walls and furniture here. Each small grid square is 25 cm."
            />
          )}
        </HStack>
      }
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
              editor={{
                editing,
                radius: clearance / 100,
                length: length / 100,
                width: width / 100,
                route: route?.roomId === map?.id ? route : undefined,
                scan,
                onScan,
                check: !busy && route?.roomId === map?.id ? (route?.depthCheck ?? 0n) : 0n,
                showSurface,
                setBusy,
                report,
                undo,
              }}
              onSurfaceLive={setSurfaceLive}
              surfaceKey={
                (showSurface || editing || stops > 1) && visible && phone
                  ? String(phone.connectedAtUnixNs)
                  : undefined
              }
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
            editing={editing}
            hasRoom={!!map?.id}
            onEdit={(active) => {
              if (!active) {
                finishRoute();
                return;
              }
              setEditRoom(map?.id ?? "");
              report("");
              setFollow(false);
              setView("top");
              setBodyWidth(width);
              setBodyLength(length);
              setMargin(Math.max(0, Math.round(clearance - radius)));
              setShowSurface(true);
            }}
            onView={setView}
            follow={follow}
            onFollow={setFollow}
            canFollow={hasPose}
            showFootprint={showFootprint}
            onShowFootprint={(show) => setFootprint({ ...footprint, [view]: show })}
            showPicture={showPicture}
            showSurface={showSurface}
            onShowSurface={setShowSurface}
            onShowPicture={setShowPicture}
            onReset={() => {
              setFollow(false);
              setResetKey((key) => key + 1);
            }}
          />
        </div>
        {(showSurface || stops > 1) && (
          <div className={styles.depthStatus} role="status" data-obstacle={route?.noRoute}>
            {stops > 1
              ? busy
                ? "Finding a detour…"
                : route?.noRoute
                  ? "No route · Move a waypoint or rescan"
                  : !surfaceLive || !route?.depthCheck
                    ? "Map only · Enable Depth on iPhone"
                    : route.unknownSegments.length
                      ? "Live path · Partial depth"
                      : "Live path · Depth updated"
              : !phone
                ? "Depth · phone offline"
                : surfaceLive
                  ? "Live depth · 5 cm"
                  : "Waiting for depth · iPhone → Adjust → Depth"}
          </div>
        )}
        {editing && (
          <div className={styles.routeEditor}>
            <div role="status" className={styles.routeTitle}>
              {notice ||
                (stops
                  ? stops === 1
                    ? "1 waypoint · tap destination"
                    : String(stops) + " waypoints · tap to extend"
                  : "Preview · Check dimensions and tap start")}
            </div>
            {stops ? (
              <span className={styles.dimensions}>
                {width} × {length} cm · {Math.ceil(clearance - 0.0001)} cm turn radius
              </span>
            ) : (
              <div className={styles.dimensionsForm}>
                <NumericField
                  label="Width"
                  units="cm"
                  value={width}
                  min={5}
                  max={100}
                  step={1}
                  fractionDigits={0}
                  onCommit={setBodyWidth}
                />
                <NumericField
                  label="Length"
                  units="cm"
                  value={length}
                  min={5}
                  max={100}
                  step={1}
                  fractionDigits={0}
                  onCommit={setBodyLength}
                />
                <NumericField
                  label="Margin"
                  units="cm"
                  value={margin}
                  min={0}
                  max={25}
                  step={1}
                  fractionDigits={0}
                  onCommit={setMargin}
                />
              </div>
            )}
            <HStack gap={2}>
              <Button size="sm" label="Undo" isDisabled={!stops} onClick={() => undo.current?.()} />
              <Button
                size="sm"
                label="Clear route"
                variant="ghost"
                onClick={() => {
                  report(
                    publishRoute({ roomId: editRoom }) ? "" : "Reconnect to clear the preview.",
                  );
                }}
              />
              <Button size="sm" label="Done" onClick={finishRoute} />
            </HStack>
          </div>
        )}
        {showPicture && !editing && <CameraCard picture={picture} />}
      </div>
    </Panel>
  );
}
