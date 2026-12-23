import { useEffect, useEffectEvent, useMemo, useRef } from "react";
import { useThree } from "@react-three/fiber";
import { Color, DynamicDrawUsage, Matrix4, type InstancedMesh } from "three";
import { useSceneColors } from "../../scene/useSceneColors";
import { topics, usePublish, useTopicListener } from "../../sync";
import { levelCells } from "./floorPlane";
import { MAX_CELLS, Surface } from "./surface";
import { isObstacleHeight } from "./voxelPlanner";

export interface Scan {
  roomId: string;
  cells: ReadonlySet<number>;
  fresh: () => boolean;
  ageMs: () => number;
  confirm: (check: bigint) => void;
}

export function LiveSurface({
  roomId,
  onLive,
  level,
  visible,
  onScan,
  check,
}: {
  roomId: string;
  onLive: (live: boolean) => void;
  level: number;
  visible: boolean;
  onScan: (scan: Scan | undefined) => void;
  check: bigint;
}) {
  const colors = useSceneColors();
  const invalidate = useThree((state) => state.invalidate);
  const publish = usePublish(topics.spatialSurfaceInterest);
  const surface = useMemo(() => new Surface(), []);
  const mesh = useRef<InstancedMesh>(null);
  const lastSent = useRef(0n);
  const scan = useMemo(
    () => ({
      roomId,
      cells: surface.cells,
      fresh: () => surface.isFresh() && !!surface.cells.size,
      ageMs: () => surface.ageMs(),
      confirm(value: bigint) {
        surface.confirm(value);
        if (
          surface.activeCheck(value) &&
          value !== lastSent.current &&
          publish({ activeCheck: value })
        )
          lastSent.current = value;
      },
    }),
    [surface, publish, roomId],
  );
  function draw() {
    const target = mesh.current;
    if (!target) return;
    const matrix = new Matrix4(),
      color = new Color(),
      cyan = new Color(colors.window),
      orange = new Color(colors.door),
      purple = new Color(colors.searching);
    let i = 0;
    for (const key of levelCells(surface.cells, level)) {
      const x = ((key & 2047) - 1023.5) / 20,
        y = (((key >>> 11) & 1023) - 511.5) / 20,
        z = ((key >>> 21) - 1023.5) / 20;
      const height = y - level;
      if (height < -0.05) continue;
      const floor = height <= 0.05;
      matrix
        .makeScale(0.048, floor ? 0.005 : 0.048, 0.048)
        .setPosition(x, floor ? level + 0.008 : y, z);
      target.setMatrixAt(i, matrix);
      if (floor) color.set(colors.floor).lerp(cyan, 0.24);
      else if (isObstacleHeight(height)) color.set(colors.limited).lerp(orange, height);
      else color.set(colors.window).lerp(purple, Math.min(1, (height - 0.5) / 2));
      target.setColorAt(i++, color);
    }
    target.count = i;
    for (const buffer of [target.instanceMatrix, target.instanceColor]) {
      if (!buffer) continue;
      buffer.setUsage(DynamicDrawUsage);
      buffer.clearUpdateRanges();
      if (i) {
        buffer.addUpdateRange(0, i * buffer.itemSize);
        buffer.needsUpdate = true;
      }
    }
    invalidate();
  }
  const redraw = useEffectEvent(draw);
  useEffect(() => {
    if (visible) redraw();
  }, [visible, level, colors]);
  function refresh() {
    const live = scan.fresh();
    if (!live) lastSent.current = 0n;
    onLive(live);
    onScan(live ? { ...scan, cells: levelCells(surface.cells, level) } : undefined);
    if (visible) draw();
  }
  useTopicListener(
    topics.spatialSurfaceUpdate,
    (update) => {
      if (update.roomId !== roomId) {
        if (surface.needsSnapshot) return;
        surface.clear();
      } else if (!surface.apply(update)) return;
      refresh();
      if (surface.needsSnapshot) publish({ needsSnapshot: true });
    },
    { replayLatest: false },
  );
  const expire = useEffectEvent(() => {
    if (!surface.needsSnapshot && !surface.isFresh()) {
      surface.clear();
      refresh();
      publish({ needsSnapshot: true });
    }
  });
  const activeCheck = useEffectEvent(() => surface.activeCheck(check));
  useEffect(() => {
    function renew() {
      publish({
        needsSnapshot: surface.needsSnapshot,
        activeCheck: activeCheck(),
      });
    }
    renew();
    const timer = window.setInterval(renew, 2000);
    const expiry = window.setInterval(() => expire(), 500);
    return () => {
      window.clearInterval(timer);
      window.clearInterval(expiry);
      surface.clear();
      onScan(undefined);
      onLive(false);
    };
  }, [surface, scan, publish, onScan, onLive]);
  return visible ? (
    <instancedMesh ref={mesh} args={[undefined, undefined, MAX_CELLS]} frustumCulled={false}>
      <boxGeometry args={[1, 1, 1]} />
      <meshLambertMaterial transparent opacity={0.82} />
    </instancedMesh>
  ) : null;
}
