import { Icon } from "@astryxdesign/core/Icon";
import { IconButton } from "@astryxdesign/core/IconButton";
import { ToggleButton } from "@astryxdesign/core/ToggleButton";
import { Toolbar } from "@astryxdesign/core/Toolbar";
import { Route, Layers, LocateFixed, Navigation, Scan } from "lucide-react";
import { Popover } from "@astryxdesign/core/Popover";
import { SegmentedControl, SegmentedControlItem } from "@astryxdesign/core/SegmentedControl";
import { lazy, Suspense } from "react";
import { Spinner } from "@astryxdesign/core/Spinner";

import type { CameraView } from "./framing";

const MapLayers = lazy(() => import("./MapLayers"));

/** What tapping the floor does: add waypoints to a preview, or pick where to drive. */
export type MapTool = "plan" | "go";

export interface SceneControlsProps {
  tool: MapTool | undefined;
  onTool: (tool: MapTool | undefined) => void;
  hasRoom: boolean;
  view: CameraView;
  onView: (view: CameraView) => void;
  follow: boolean;
  onFollow: (follow: boolean) => void;
  canFollow: boolean;
  showFootprint: boolean;
  onShowFootprint: (show: boolean) => void;
  showSurface: boolean;
  onShowSurface: (show: boolean) => void;
  showPicture: boolean;
  onShowPicture: (show: boolean) => void;
  onReset: () => void;
}

/** View controls floating in the corner of the room view. */
export function SceneControls({
  tool,
  onTool,
  hasRoom,
  view,
  onView,
  follow,
  onFollow,
  canFollow,
  showFootprint,
  onShowFootprint,
  showSurface,
  onShowSurface,
  showPicture,
  onShowPicture,
  onReset,
}: SceneControlsProps) {
  return (
    <Toolbar
      label="Room view"
      orientation="horizontal"
      gap={1}
      startContent={
        <>
          <SegmentedControl
            label="View"
            size="sm"
            value={view}
            onChange={(v) => onView(v === "top" ? "top" : "orbit")}
          >
            <SegmentedControlItem value="orbit" label="3D" />
            <SegmentedControlItem value="top" label="2D" />
          </SegmentedControl>
          <ToggleButton
            label="Follow robot"
            tooltip={
              canFollow || follow
                ? "Follow behind the robot"
                : "Follow robot: waiting for the phone's position"
            }
            icon={<Icon icon={LocateFixed} />}
            isIconOnly
            size="sm"
            isPressed={follow}
            onPressedChange={onFollow}
            isDisabled={!follow && !canFollow}
          />
          <Popover
            label="Map layers"
            placement="below"
            alignment="end"
            width={260}
            content={
              <Suspense fallback={<Spinner size="sm" aria-label="Loading layers" />}>
                <MapLayers
                  {...{
                    showPicture,
                    onShowPicture,
                    showFootprint,
                    onShowFootprint,
                    showSurface,
                    onShowSurface,
                  }}
                />
              </Suspense>
            }
          >
            <IconButton
              label="Map layers"
              icon={<Icon icon={Layers} />}
              size="sm"
              tooltip="Map layers"
            />
          </Popover>
          <ToggleButton
            label="Plan route"
            tooltip="Plan a route on the floor"
            icon={<Icon icon={Route} />}
            size="sm"
            isPressed={tool === "plan"}
            onPressedChange={(on) => onTool(on ? "plan" : undefined)}
            isDisabled={!hasRoom}
          />
          <ToggleButton
            label="Go to"
            tooltip="Tap a destination and drive there"
            icon={<Icon icon={Navigation} />}
            size="sm"
            isPressed={tool === "go"}
            onPressedChange={(on) => onTool(on ? "go" : undefined)}
            isDisabled={!hasRoom || !canFollow}
          />
          <IconButton
            label="Frame the room"
            icon={<Icon icon={Scan} />}
            size="sm"
            onClick={onReset}
            tooltip="Frame the room"
          />
        </>
      }
    />
  );
}
