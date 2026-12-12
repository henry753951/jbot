import { Icon } from "@astryxdesign/core/Icon";
import { IconButton } from "@astryxdesign/core/IconButton";
import { ToggleButton } from "@astryxdesign/core/ToggleButton";
import { Toolbar } from "@astryxdesign/core/Toolbar";
import { Footprints, Image, LocateFixed, Map as MapIcon, Scan } from "lucide-react";

import type { CameraView } from "./framing";

interface SceneControlsProps {
  view: CameraView;
  onView: (view: CameraView) => void;
  follow: boolean;
  onFollow: (follow: boolean) => void;
  canFollow: boolean;
  showFootprint: boolean;
  onShowFootprint: (show: boolean) => void;
  showPicture: boolean;
  onShowPicture: (show: boolean) => void;
  onReset: () => void;
}

/** View controls floating in the corner of the room view. */
export function SceneControls({
  view,
  onView,
  follow,
  onFollow,
  canFollow,
  showFootprint,
  onShowFootprint,
  showPicture,
  onShowPicture,
  onReset,
}: SceneControlsProps) {
  const isTop = view === "top";
  return (
    <Toolbar
      label="Room view"
      orientation="vertical"
      gap={1}
      startContent={
        <>
          <ToggleButton
            label="Top-down view"
            icon={<Icon icon={MapIcon} />}
            isIconOnly
            size="sm"
            elevation="low"
            isPressed={isTop}
            onPressedChange={(isPressed) => onView(isPressed ? "top" : "orbit")}
          />
          <ToggleButton
            label="Follow robot"
            tooltip={
              canFollow || follow
                ? "Follow robot"
                : "Follow robot: waiting for the phone's position"
            }
            icon={<Icon icon={LocateFixed} />}
            isIconOnly
            size="sm"
            elevation="low"
            isPressed={follow}
            onPressedChange={onFollow}
            isDisabled={!follow && !canFollow}
          />
          <ToggleButton
            label="Camera floor footprint"
            tooltip="Where the camera's view meets the floor"
            icon={<Icon icon={Footprints} />}
            isIconOnly
            size="sm"
            elevation="low"
            isPressed={showFootprint}
            onPressedChange={onShowFootprint}
          />
          <ToggleButton
            label="Camera picture"
            tooltip="Camera picture and detections"
            icon={<Icon icon={Image} />}
            isIconOnly
            size="sm"
            elevation="low"
            isPressed={showPicture}
            onPressedChange={onShowPicture}
          />
          <IconButton
            label="Frame the room"
            icon={<Icon icon={Scan} />}
            size="sm"
            elevation="low"
            onClick={onReset}
            tooltip="Frame the room"
          />
        </>
      }
    />
  );
}
