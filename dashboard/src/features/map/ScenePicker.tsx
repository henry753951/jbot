import { useEffect, useMemo, useRef } from "react";
import type { RefObject } from "react";
import { useFrame, useThree } from "@react-three/fiber";
import { BoxGeometry, EdgesGeometry, Matrix4, Raycaster, Vector2, Vector3 } from "three";
import type { Camera, Group, Object3D } from "three";

import { OrientedBox, pickNearest } from "../../scene/picking";
import type { PickTarget, PickView } from "../../scene/picking";
import { useGeometry } from "../../scene/solids";
import { useSceneColors } from "../../scene/useSceneColors";
import { followTarget } from "./roomTargets";

export interface PickerOverlay {
  /** Positioned over the canvas; the picker writes its text and place. */
  tooltip: RefObject<HTMLDivElement | null>;
  /** A polite live region: what keyboard selection lands on is read out. */
  announcer: RefObject<HTMLElement | null>;
  /** Focusable element around the canvas that takes the arrow keys. */
  keyboardRoot: RefObject<HTMLElement | null>;
}

/** Something that moves with the pose, picked by a box fixed to its object. */
export interface MovingTarget {
  label: () => string;
  object: RefObject<Object3D | null>;
  /** Box centre in the object's own frame, metres. */
  offset: Vector3;
  half: Vector3;
}

interface ScenePickerProps extends PickerOverlay {
  /** Ahead of `targets` in keyboard order. */
  moving: readonly MovingTarget[];
  targets: readonly PickTarget[];
}

/** A press that moves less than this and lifts within TAP_MS is a tap, not an orbit. */
const TAP_PX = 8;
const TAP_MS = 400;
const TOOLTIP_GAP_PX = 10;

type Selection = "none" | "hover" | "tap" | "keyboard";

function createPickState() {
  return {
    pointer: new Vector2(),
    isPointerInside: false,
    isPressed: false,
    isStale: false,
    wasCameraMoving: false,
    lastCamera: new Matrix4(),
    active: -1,
    selection: "none" as Selection,
    press: { x: 0, y: 0, time: 0 },
    box: new OrientedBox(),
    raycaster: new Raycaster(),
    anchor: new Vector3(),
    view: { camera: new Vector3(), focus: new Vector3() } satisfies PickView,
    shown: { text: "", x: NaN, y: NaN, width: 0, height: 0 },
  };
}

type PickState = ReturnType<typeof createPickState>;

/** Moves the outline onto the active target and the tooltip above it, touching the DOM only on change. */
function placeOverlay(
  pick: PickState,
  target: PickTarget | undefined,
  camera: Camera,
  size: { width: number; height: number },
  highlight: Group | null,
  element: HTMLDivElement | null,
) {
  const isShown = target !== undefined && !pick.isPressed && target.place(pick.box, pick.view);
  if (highlight) {
    highlight.visible = isShown;
    if (isShown) {
      highlight.position.copy(pick.box.center);
      highlight.quaternion.copy(pick.box.quaternion);
      highlight.scale.copy(pick.box.half).multiplyScalar(2);
    }
  }
  if (!element) return;
  if (!isShown) {
    element.hidden = true;
    return;
  }
  element.hidden = false;
  const shown = pick.shown;
  const text = target.label();
  if (text !== shown.text) {
    element.textContent = text;
    shown.text = text;
    shown.width = element.offsetWidth;
    shown.height = element.offsetHeight;
  }
  const anchor = pick.anchor.copy(pick.box.center);
  anchor.y += pick.box.halfHeight();
  anchor.project(camera);
  const halfWidth = shown.width / 2 + 4;
  const x = Math.min(
    Math.max(((anchor.x + 1) / 2) * size.width, halfWidth),
    size.width - halfWidth,
  );
  // The tooltip hangs above y; near the top edge it is held inside the view.
  const y = Math.max(((1 - anchor.y) / 2) * size.height - TOOLTIP_GAP_PX, shown.height + 4);
  if (Math.abs(x - shown.x) < 0.5 && Math.abs(y - shown.y) < 0.5) return;
  shown.x = x;
  shown.y = y;
  element.style.transform = `translate(${x.toFixed(1)}px, ${y.toFixed(1)}px) translate(-50%, -100%)`;
}

/**
 * Names whatever is under the pointer, under a tap, or reached with the arrow
 * keys, with a quiet outline in the scene and a tooltip over it. Everything
 * happens outside React: pointer moves only mark the pick stale, and the next
 * frame casts one ray against a few oriented boxes. With the pointer and the
 * camera still, nothing is cast at all.
 */
export function ScenePicker({
  moving,
  targets: fixedTargets,
  tooltip,
  announcer,
  keyboardRoot,
}: ScenePickerProps) {
  const colors = useSceneColors();
  const { gl, camera, controls, invalidate } = useThree();
  const highlight = useRef<Group>(null);
  const unit = useGeometry(useMemo(() => new BoxGeometry(1, 1, 1), []));
  const edges = useGeometry(useMemo(() => new EdgesGeometry(unit), [unit]));
  const state = useRef<PickState>(null);
  const targets = useRef<readonly PickTarget[]>([]);

  useEffect(() => {
    targets.current = [
      ...moving.map(({ label, object, offset, half }) =>
        followTarget(label, () => object.current, offset, half),
      ),
      ...fixedTargets,
    ];
    state.current ??= createPickState();
    const pick = state.current;
    pick.active = -1;
    pick.selection = "none";
    pick.isStale = pick.isPointerInside;
    invalidate();
  }, [moving, fixedTargets, invalidate]);

  useEffect(() => {
    state.current ??= createPickState();
    const pick = state.current;
    const canvas = gl.domElement;
    const root = keyboardRoot.current;
    function select(index: number, selection: Selection) {
      pick.active = index;
      pick.selection = index < 0 ? "none" : selection;
      invalidate();
    }
    function setPointer(event: PointerEvent) {
      const rect = canvas.getBoundingClientRect();
      pick.pointer.set(
        ((event.clientX - rect.left) / rect.width) * 2 - 1,
        -((event.clientY - rect.top) / rect.height) * 2 + 1,
      );
    }
    function onMove(event: PointerEvent) {
      if (event.pointerType !== "mouse") return;
      setPointer(event);
      pick.isPointerInside = true;
      pick.isPressed = event.buttons !== 0;
      if (pick.selection === "keyboard" || pick.isPressed) return;
      pick.isStale = true;
      invalidate();
    }
    function onDown(event: PointerEvent) {
      pick.isPressed = true;
      pick.press = { x: event.clientX, y: event.clientY, time: event.timeStamp };
      invalidate();
    }
    function onUp(event: PointerEvent) {
      pick.isPressed = false;
      const isTap =
        Math.hypot(event.clientX - pick.press.x, event.clientY - pick.press.y) < TAP_PX &&
        event.timeStamp - pick.press.time < TAP_MS;
      if (event.pointerType === "mouse") {
        pick.isStale = pick.selection !== "keyboard";
      } else if (isTap) {
        setPointer(event);
        pick.selection = "tap";
        pick.isStale = true;
      }
      invalidate();
    }
    function onLeave(event: PointerEvent) {
      if (event.pointerType !== "mouse") return;
      pick.isPointerInside = false;
      if (pick.selection === "hover") select(-1, "none");
    }
    function onKey(event: KeyboardEvent) {
      // The view controls sit inside the same region and use the arrows themselves.
      if (event.target !== root) return;
      if (event.key === "Escape" && pick.selection !== "none") {
        event.preventDefault();
        select(-1, "none");
        return;
      }
      const step = ARROW_STEPS[event.key];
      const all = targets.current;
      if (step === undefined || all.length === 0) return;
      event.preventDefault();
      const from = pick.selection === "keyboard" ? pick.active : step > 0 ? -1 : 0;
      const next = (from + step + all.length) % all.length;
      select(next, "keyboard");
      if (announcer.current) announcer.current.textContent = all[next]?.label() ?? "";
    }
    function onBlur() {
      if (pick.selection === "keyboard") select(-1, "none");
    }
    canvas.addEventListener("pointermove", onMove);
    canvas.addEventListener("pointerdown", onDown);
    canvas.addEventListener("pointerup", onUp);
    canvas.addEventListener("pointerleave", onLeave);
    root?.addEventListener("keydown", onKey);
    root?.addEventListener("blur", onBlur);
    return () => {
      canvas.removeEventListener("pointermove", onMove);
      canvas.removeEventListener("pointerdown", onDown);
      canvas.removeEventListener("pointerup", onUp);
      canvas.removeEventListener("pointerleave", onLeave);
      root?.removeEventListener("keydown", onKey);
      root?.removeEventListener("blur", onBlur);
    };
  }, [gl, keyboardRoot, announcer, invalidate]);

  useFrame(({ size }) => {
    const pick = state.current;
    if (!pick) return;
    pick.view.camera.copy(camera.position);
    if (controls && "target" in controls && controls.target instanceof Vector3) {
      pick.view.focus.copy(controls.target);
    }

    // A camera that has just come to rest may have slid something new under a
    // still pointer; re-pick once then rather than on every frame of the flight.
    const isCameraMoving = !pick.lastCamera.equals(camera.matrixWorld);
    pick.lastCamera.copy(camera.matrixWorld);
    if (!isCameraMoving && pick.wasCameraMoving && pick.selection !== "keyboard") {
      pick.isStale ||= pick.isPointerInside || pick.selection === "tap";
    }
    pick.wasCameraMoving = isCameraMoving;

    if (pick.isStale && !pick.isPressed) {
      pick.isStale = false;
      if (pick.selection !== "keyboard") {
        pick.raycaster.setFromCamera(pick.pointer, camera);
        const hit = pickNearest(pick.raycaster.ray, targets.current, pick.view);
        pick.active = hit;
        if (hit < 0) pick.selection = "none";
        else if (pick.selection !== "tap") pick.selection = "hover";
      }
    }
    placeOverlay(
      pick,
      targets.current[pick.active],
      camera,
      size,
      highlight.current,
      tooltip.current,
    );
  });

  return (
    <group ref={highlight} visible={false}>
      <mesh geometry={unit} renderOrder={4}>
        <meshBasicMaterial
          color={colors.highlight}
          transparent
          opacity={0.1}
          depthWrite={false}
          toneMapped={false}
        />
      </mesh>
      <lineSegments geometry={edges} renderOrder={4}>
        <lineBasicMaterial
          color={colors.highlight}
          transparent
          opacity={0.6}
          depthTest={false}
          depthWrite={false}
          toneMapped={false}
        />
      </lineSegments>
    </group>
  );
}

const ARROW_STEPS: Partial<Record<string, 1 | -1>> = {
  ArrowRight: 1,
  ArrowDown: 1,
  ArrowLeft: -1,
  ArrowUp: -1,
};
