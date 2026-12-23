import { create } from "@bufbuild/protobuf";
import { RoutePreviewSchema, type RoutePreview } from "../../gen/proto/jbot/v1/spatial_pb";
import type { RouteAssessment } from "./clearance";
import { useEffect, useEffectEvent, useRef, useLayoutEffect } from "react";
import { checked, withdrawn, type PlanRequest } from "./liveRoute";
import type { Scan } from "./LiveSurface";
import { Color, DoubleSide } from "three";
import { useMemo, useImperativeHandle, type Ref } from "react";
import { BufferGeometry, Float32BufferAttribute, Vector2 } from "three";
import type { RoomMap } from "../../gen/proto/jbot/v1/spatial_pb";
import { useGeometry } from "../../scene/solids";
import { useSceneColors } from "../../scene/useSceneColors";
import { topics, usePublish } from "../../sync";
import { planner } from "./route";
import { pathAhead } from "./follower";
import { useNavigation } from "./useNavigation";
import { useTravelled } from "./useTravelled";
import type { Navigation } from "./useNavigation";

export interface RouteEditor {
  undo: Ref<() => void>;
  editing: boolean;
  /** Set while tapping picks a destination to drive to instead of a waypoint. */
  navigation: Navigation | undefined;
  radius: number;
  width: number;
  route: RoutePreview | undefined;
  length: number;
  scan: Scan | undefined;
  onScan: (scan: Scan | undefined) => void;
  check: bigint;
  showSurface: boolean;
  setBusy: (busy: boolean) => void;
  report: (message: string) => void;
}

/** Waypoints as they come back from the hub, rounded to 32-bit floats. */
function stopsKey({ roomId, waypoints }: RoutePreview) {
  return [
    roomId,
    ...waypoints.map((p) => `${String(Math.fround(p.x))},${String(Math.fround(p.z))}`),
  ].join(" ");
}

/** `firstSegment` is the index `points` starts at in the assessed path, and
 * `travelledM` its distance along it, which keeps the arrows in place. */
function ribbon(
  { points, firstSegment }: ReturnType<typeof pathAhead>,
  travelledM: number,
  height: number,
  width: number,
  colors: ReturnType<typeof useSceneColors>,
  assessment?: RouteAssessment,
) {
  const vertices: number[] = [],
    rgb: number[] = [];
  const blocked = new Set(assessment?.blockedSegments),
    unknown = new Set(assessment?.unknownSegments);
  const normal = (a: Vector2, b: Vector2) => new Vector2(a.y - b.y, b.x - a.x).normalize();
  const sides = points.map((p, i) => {
    const a = points[i - 1],
      b = points[i + 1];
    const u = a ? normal(a, p) : normal(p, b ?? p),
      v = b ? normal(p, b) : u;
    const joint = u.clone().add(v).normalize();
    return joint.lengthSq() < 0.001 ? v : joint.multiplyScalar(1 / Math.max(0.7, joint.dot(v)));
  });
  function quad(a: Vector2, b: Vector2, c: Vector2, d: Vector2, tone: string, lift = 0) {
    const color = new Color(tone);
    for (const p of [a, b, c, c, b, d]) {
      vertices.push(p.x, height + lift, p.y);
      rgb.push(color.r, color.g, color.b);
    }
  }
  const spacing = Math.max(0.55, width * 3);
  let offset = width * 1.6 - travelledM;
  while (offset < 0) offset += spacing;
  let arrows = 0;
  for (const [i, a] of points.entries()) {
    const b = points[i + 1],
      u = sides[i],
      v = sides[i + 1];
    if (!b || !u || !v) continue;
    const strip = (s: number, t: number, tone: string) =>
      quad(
        a.clone().addScaledVector(u, s * width),
        b.clone().addScaledVector(v, s * width),
        a.clone().addScaledVector(u, t * width),
        b.clone().addScaledVector(v, t * width),
        tone,
      );
    const segment = firstSegment + i;
    const edge = blocked.has(segment)
      ? colors.door
      : !assessment || unknown.has(segment)
        ? colors.limited
        : colors.shell;
    strip(-0.435, 0.435, blocked.has(segment) ? colors.conflict : colors.route);
    strip(-0.5, -0.435, edge);
    strip(0.435, 0.5, edge);
    const length = a.distanceTo(b),
      axis = b.clone().sub(a).normalize(),
      cross = normal(a, b);
    for (; offset < length && arrows < 512; offset += spacing) {
      arrows++;
      const tip = a.clone().addScaledVector(axis, offset);
      for (const sign of [-1, 1]) {
        const end = tip
          .clone()
          .addScaledVector(axis, -width * 0.21)
          .addScaledVector(cross, sign * width * 0.23);
        quad(
          tip,
          end,
          tip.clone().addScaledVector(axis, -width * 0.1),
          end.clone().addScaledVector(axis, -width * 0.1),
          colors.shell,
          0.003,
        );
      }
    }
    offset -= length;
  }
  return new BufferGeometry()
    .setAttribute("position", new Float32BufferAttribute(vertices, 3))
    .setAttribute("color", new Float32BufferAttribute(rgb, 3));
}
export function RouteLayer({ map, editor }: { map: RoomMap; editor: RouteEditor }) {
  const publish = usePublish(topics.spatialRoutePreview);
  const colors = useSceneColors();
  const current = editor.route;
  const worker = useRef<Worker | null>(null);
  const pending = useRef<RoutePreview | undefined>(undefined);
  /** The waypoints this page asked for. Only their page checks and replans a route;
   * several doing so would keep overruling each other. */
  const planned = useRef("");
  const retry = useRef(0);
  const deferred = useRef<number | undefined>(undefined);
  const solver = useMemo(() => planner(map, editor.radius), [map, editor.radius]);
  const height = solver.level + 0.027;
  const path = useMemo(
    () =>
      current &&
      current.path.length <= 512 &&
      current.path.every((p) => Number.isFinite(p.x) && Number.isFinite(p.z))
        ? current.path.map((p) => new Vector2(p.x, p.z))
        : [],
    [current],
  );
  const travelled = useTravelled(path, map.id);
  const scan = editor.scan?.roomId === map.id ? editor.scan : undefined;
  const status = current?.depthCheck && scan ? current : undefined;
  const line = useGeometry(
    useMemo(
      () => ribbon(pathAhead(path, travelled), travelled, height, editor.width, colors, status),
      [path, travelled, height, editor.width, colors, status],
    ),
  );
  const stops = current?.waypoints.slice(0, 24) ?? [];
  const goal = stops.at(-1);
  const robotAt = useNavigation({
    navigation: editor.navigation,
    roomId: map.id,
    path: current?.depthCheck && !current.noRoute ? path : undefined,
    goal: goal && new Vector2(goal.x, goal.z),
    scan,
    level: solver.level,
    bodyWidthM: editor.width,
    onReplan: () => {
      if (goal && !pending.current) driveTo(new Vector2(goal.x, goal.z));
    },
  });
  function driveTo(destination: Vector2) {
    const at = robotAt();
    if (!at) {
      editor.report("Waiting for the phone to find its position in this room.");
      return;
    }
    const cells = liveCells();
    if (!cells) {
      editor.report("Waiting for live depth from the iPhone.");
      return;
    }
    const start = planner(map, editor.radius, cells).settle(at);
    const request = preview([start, destination], []);
    cancel();
    editor.report("");
    planned.current = stopsKey(request);
    search(request);
  }
  function add(x: number, z: number) {
    if (!solver.hasFloor) {
      editor.report("Check the scan and clearance. A level floor is required.");
      return;
    }
    if (editor.navigation) {
      driveTo(new Vector2(x, z));
      return;
    }
    if (stops.length >= 24) {
      editor.report("24 waypoints reached. Clear to restart.");
      return;
    }
    const points = stops.map((p) => new Vector2(p.x, p.z));
    points.push(new Vector2(x, z));
    share(points);
  }
  function share(points: Vector2[]) {
    const result = solver.plan(points);
    if (points.length && !result.length) {
      editor.report("No clear path here. Try another point.");
      return;
    }
    const request = preview(points, result);
    cancel();
    editor.report("");
    planned.current = stopsKey(request);
    const evaluated = checked(request, liveCells(), stamp());
    if (evaluated) send(evaluated);
    else search(request);
  }
  function preview(points: Vector2[], line: Vector2[]) {
    const world = (p: Vector2) => ({ x: p.x, y: solver.level, z: p.y });
    return create(RoutePreviewSchema, {
      bodyWidthM: editor.width,
      bodyLengthM: editor.length,
      roomId: map.id,
      waypoints: points.map(world),
      path: line.map(world),
      clearanceM: editor.radius,
    });
  }
  function stamp() {
    return BigInt(Math.round((performance.timeOrigin + performance.now()) * 1000));
  }
  function liveCells() {
    return scan?.fresh() ? scan.cells : undefined;
  }
  function cancel() {
    if (pending.current) {
      worker.current?.terminate();
      worker.current = null;
    }
    pending.current = undefined;
    editor.setBusy(false);
  }
  function send(value: RoutePreview) {
    if (!publish(value)) editor.report("Reconnect to share the preview.");
  }
  const receive = useRef<(result: RoutePreview, submitted: Scan | undefined) => void>(
    () => undefined,
  );
  function search(request: RoutePreview) {
    const cells = liveCells();
    if (!cells || pending.current) return;
    pending.current = request;
    editor.setBusy(true);
    const task =
      worker.current ??
      new Worker(new URL("./route.worker.ts", import.meta.url), { type: "module" });
    worker.current = task;
    task.onmessage = (event: MessageEvent<RoutePreview>) => {
      if (worker.current === task) receive.current(event.data, scan);
    };
    task.onerror = () => {
      if (worker.current === task) {
        cancel();
        if (!request.noRoute) send(withdrawn(request));
        editor.report("Path search unavailable. Reload to retry.");
      }
    };
    task.postMessage({
      map,
      route: request,
      cells,
      approach: !!editor.navigation,
    } satisfies PlanRequest);
  }
  const review = useEffectEvent(() => {
    if (!current || current.waypoints.length < 2 || stopsKey(current) !== planned.current) return;
    const cells = liveCells();
    if (!cells) return;
    if (current.noRoute) {
      if (deferred.current !== undefined || pending.current) return;
      const delay = Math.max(0, retry.current - performance.now());
      deferred.current = window.setTimeout(() => {
        deferred.current = undefined;
        retry.current = performance.now() + 750;
        if (cells.size) search(current);
      }, delay);
      return;
    }
    const result = checked(current, cells, stamp());
    if (!result) {
      send(withdrawn(pending.current ?? current));
    } else if (
      !current.depthCheck ||
      current.unknownSegments.join() !== result.unknownSegments.join()
    ) {
      send(result);
    } else {
      scan?.confirm(current.depthCheck);
    }
  });
  useLayoutEffect(() => {
    receive.current = (result, submitted) => {
      const request = pending.current;
      pending.current = undefined;
      cancel();
      if (!request) return;
      const cells = liveCells();
      if (!cells) {
        editor.report("Depth changed. Check the route and retry.");
        return;
      }
      const evaluated = checked(result, cells, stamp());
      if (current?.noRoute && request === current && (result.noRoute || !evaluated)) {
        // A removal can arrive while the worker still sees a blocked snapshot.
        // Retry even when all later packets are empty heartbeats.
        if (submitted !== scan) review();
        else if (current.depthCheck) scan?.confirm(current.depthCheck);
        else if (evaluated) send(evaluated);
        return;
      }
      send(evaluated ?? withdrawn(request));
    };
  });
  const reset = useEffectEvent(() => {
    cancel();
    worker.current?.terminate();
    worker.current = null;
    window.clearTimeout(deferred.current);
    deferred.current = undefined;
    retry.current = 0;
  });
  useEffect(() => () => reset(), [current, map]);
  useEffect(() => {
    review();
  }, [current, editor.scan, map]);
  useImperativeHandle(editor.undo, () => () => {
    if (editor.editing) share(stops.slice(0, -1).map((p) => new Vector2(p.x, p.z)));
  });
  return (
    <>
      {editor.editing && (
        <mesh
          rotation={[-Math.PI / 2, 0, 0]}
          position={[0, height, 0]}
          onClick={(event) => {
            if (event.delta < 5) add(event.point.x, event.point.z);
          }}
        >
          <planeGeometry args={[200, 200]} />
          <meshBasicMaterial visible={false} />
        </mesh>
      )}
      {path.length > 1 && (
        // Above the live floor cells, which are transparent too.
        <mesh geometry={line} renderOrder={1}>
          <meshBasicMaterial
            vertexColors
            side={DoubleSide}
            transparent
            opacity={0.82}
            depthWrite={false}
          />
        </mesh>
      )}
      {stops.map((p, i) =>
        i === 0 && travelled > 0 ? null : (
          <mesh
            key={i}
            renderOrder={2}
            position={[p.x, height + 0.01, p.z]}
            rotation={[-Math.PI / 2, 0, 0]}
          >
            <ringGeometry args={[0.055, 0.094, 24]} />
            <meshBasicMaterial color={i === stops.length - 1 ? colors.opening : colors.marker} />
          </mesh>
        ),
      )}
    </>
  );
}
