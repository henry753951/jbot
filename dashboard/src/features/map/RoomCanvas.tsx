import { useLayoutEffect, useMemo, useRef } from "react";
import type { RefObject } from "react";
import { NeutralToneMapping, Quaternion, SRGBColorSpace, Vector3 } from "three";
import type { Group } from "three";
import { Canvas, useThree } from "@react-three/fiber";

import type { RoomMap } from "../../gen/proto/jbot/v1/spatial_pb";
import { FloorGrid } from "../../scene/FloorGrid";
import type { FieldOfView } from "../../scene/frustum";
import { GLYPH_FAR, GLYPH_NEAR, PhoneCamera } from "../../scene/PhoneCamera";
import type { CameraPose } from "../../scene/PhoneCamera";
import { RobotMarker } from "../../scene/RobotMarker";
import type { GroundPose } from "../../scene/RobotMarker";
import { floorLevel } from "../../scene/roomGeometry";
import { RoomLayout } from "../../scene/RoomLayout";
import { useSceneColors } from "../../scene/useSceneColors";
import { topics, useTopic, useTopicListener, useTopicSelector } from "../../sync";
import { CameraControls } from "./CameraControls";
import type { CameraPicture } from "./cameraPicture";
import { DEFAULT_FRAMING, roomFraming } from "./framing";
import type { CameraView } from "./framing";
import { LiveSurface } from "./LiveSurface";
import { robotGroundPose, sameDisplayPose } from "./robotGroundPose";
import { roomTargets } from "./roomTargets";
import { cameraLabel, cameraPoseLabel } from "./sceneLabels";
import { RouteLayer } from "./RouteLayer";
import type { RouteEditor } from "./RouteLayer";
import { ScenePicker } from "./ScenePicker";
import type { MovingTarget, PickerOverlay } from "./ScenePicker";
import { usePictureTexture } from "./usePictureTexture";

interface PhoneRigProps {
  robot: RefObject<Group | null>;
  camera: RefObject<Group | null>;
  level: number;
  fov: FieldOfView;
  view: CameraView;
  showFootprint: boolean;
  picture: CameraPicture;
}

/**
 * The robot and the phone strapped to it, driven by every pose sample without
 * re-rendering: samples land in refs that the markers ease toward. Only a
 * change of tracking state or of whether there is a pose at all renders.
 */
function PhoneRig({ robot, camera, level, fov, view, showFootprint, picture }: PhoneRigProps) {
  const invalidate = useThree((state) => state.invalidate);
  const mount = useTopic(topics.spatialPhoneMount);
  const tracking = useTopicSelector(topics.spatialPhonePose, (sample) => sample?.tracking);
  const hasPose = useTopicSelector(
    topics.spatialPhonePose,
    (sample) => sample?.pose?.position !== undefined && sample.pose.orientation !== undefined,
  );
  const ground = useRef<GroundPose>(null);
  const lens = useRef<CameraPose>(null);
  const previousMount = useRef(mount);
  const facePicture = usePictureTexture(picture, lens);
  useTopicListener(topics.spatialPhonePose, ({ pose }) => {
    if (!pose?.position || !pose.orientation) return;
    const { position, orientation } = pose;
    const { x, y, z, w } = orientation;
    const last = lens.current;
    // Compare to the last rendered target, so small movements accumulate.
    if (last && previousMount.current === mount && sameDisplayPose(last, { position, orientation }))
      return;
    previousMount.current = mount;
    ground.current = robotGroundPose({ position, orientation }, mount);
    lens.current ??= { position: new Vector3(), quaternion: new Quaternion() };
    lens.current.position.set(position.x, position.y, position.z);
    lens.current.quaternion.set(x, y, z, w).normalize();
    invalidate();
  });
  if (!hasPose || tracking === undefined) return null;
  return (
    <>
      <RobotMarker robot={robot} target={ground} level={level} tracking={tracking} />
      <PhoneCamera
        camera={camera}
        target={lens}
        fov={fov}
        level={level}
        view={view === "top" ? "plan" : "perspective"}
        showFootprint={showFootprint}
        picture={facePicture}
      />
    </>
  );
}

interface RoomCanvasProps {
  editor: RouteEditor;
  onSurfaceLive: (live: boolean) => void;
  surfaceKey: string | undefined;
  map: RoomMap | undefined;
  view: CameraView;
  follow: boolean;
  resetKey: number;
  showFootprint: boolean;
  fov: FieldOfView;
  isDefaultFov: boolean;
  overlay: PickerOverlay;
  picture: CameraPicture;
}

const ROBOT_BOX = { offset: new Vector3(0, 0.1, 0.01), half: new Vector3(0.1, 0.1, 0.12) };

/** The camera glyph's box: its view pyramid, plus a margin so the small glyph is easy to hover. */
function phoneBox(fov: FieldOfView) {
  const margin = 0.02;
  return {
    offset: new Vector3(0, 0, -(GLYPH_NEAR + GLYPH_FAR) / 2),
    half: new Vector3(
      GLYPH_FAR * Math.tan(fov.x / 2) + margin,
      GLYPH_FAR * Math.tan(fov.y / 2) + margin,
      (GLYPH_FAR - GLYPH_NEAR) / 2 + margin,
    ),
  };
}

export function RoomCanvas({
  surfaceKey,
  editor,
  onSurfaceLive,
  map,
  view,
  follow,
  resetKey,
  showFootprint,
  fov,
  isDefaultFov,
  overlay,
  picture,
}: RoomCanvasProps) {
  const colors = useSceneColors();
  // Like the planner: chairs move, and live depth shows where they are now.
  const showsChairs = editor.scan === undefined;
  const furniture = useMemo(
    () => map?.objects.filter((item) => showsChairs || item.category !== "chair") ?? [],
    [map, showsChairs],
  );
  const robot = useRef<Group>(null);
  const camera = useRef<Group>(null);
  const bounds = useMemo(() => (map ? roomFraming(map) : DEFAULT_FRAMING), [map]);
  const level = useMemo(() => (map ? floorLevel(map.surfaces) : 0), [map]);
  const frameKey = map === undefined ? "none" : `${map.id}@${String(map.scannedAtUnixNs)}`;
  const cameraText = useRef("");
  const cameraName = cameraLabel(fov.x, isDefaultFov);
  useLayoutEffect(() => {
    cameraText.current = cameraName;
  }, [cameraName]);
  const targets = useMemo(() => (map ? roomTargets(map) : []), [map]);
  const moving = useMemo<MovingTarget[]>(
    () => [
      { label: () => "Robot", object: robot, ...ROBOT_BOX },
      {
        label: () => {
          const pose = camera.current;
          return pose
            ? `${cameraText.current}\n${cameraPoseLabel(pose.position, pose.quaternion)}`
            : cameraText.current;
        },
        object: camera,
        ...phoneBox(fov),
      },
    ],
    [fov],
  );
  return (
    <Canvas
      camera={{ fov: 38, near: 0.02, far: 1000 }}
      dpr={[1, 1.5]}
      frameloop="demand"
      resize={{ debounce: 0 }}
      gl={{ antialias: true, toneMapping: NeutralToneMapping, outputColorSpace: SRGBColorSpace }}
    >
      <color attach="background" args={[colors.background]} />
      <hemisphereLight color={colors.shell} groundColor={colors.grid} intensity={2.2} />
      <directionalLight position={[4, 8, 5]} color={colors.shell} intensity={2.25} />
      <FloorGrid level={level} />
      {map && <RoomLayout surfaces={map.surfaces} objects={furniture} level={level} />}
      {surfaceKey && (
        <LiveSurface
          onLive={onSurfaceLive}
          level={level}
          visible={editor.showSurface}
          onScan={editor.onScan}
          check={editor.check}
          key={surfaceKey + ":" + (map?.id ?? "")}
          roomId={map?.id ?? ""}
        />
      )}
      <PhoneRig
        key={frameKey}
        robot={robot}
        camera={camera}
        level={level}
        fov={fov}
        view={view}
        showFootprint={showFootprint}
        picture={picture}
      />
      <CameraControls
        bounds={bounds}
        view={view}
        frameKey={frameKey}
        follow={follow}
        resetKey={resetKey}
        robot={robot}
      />
      {map?.id && <RouteLayer map={map} editor={editor} />}
      {!editor.editing && <ScenePicker moving={moving} targets={targets} {...overlay} />}
    </Canvas>
  );
}
