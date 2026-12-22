import { Switch } from "@astryxdesign/core/Switch";
import { VStack } from "@astryxdesign/core/VStack";
import type { SceneControlsProps } from "./SceneControls";

export default function MapLayers({
  showPicture,
  onShowPicture,
  showFootprint,
  onShowFootprint,
  showSurface,
  onShowSurface,
}: Pick<
  SceneControlsProps,
  | "showPicture"
  | "onShowPicture"
  | "showFootprint"
  | "onShowFootprint"
  | "showSurface"
  | "onShowSurface"
>) {
  return (
    <VStack gap={3}>
      <Switch label="Camera picture" value={showPicture} onChange={onShowPicture} />
      <Switch label="Camera floor footprint" value={showFootprint} onChange={onShowFootprint} />
      <Switch
        label="Live depth"
        value={showSurface}
        onChange={onShowSurface}
        description="On iPhone, enable Adjust → Depth."
      />
    </VStack>
  );
}
