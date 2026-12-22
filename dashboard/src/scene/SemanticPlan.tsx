import {
  useEffect,
  useId,
  useMemo,
  useRef,
  useState,
  type PointerEvent,
  type ReactNode,
} from "react";

import type { MapLabel, RoomMap } from "../gen/proto/jbot/v1/spatial_pb";
import { planBounds, planItems, type PlanItem } from "./planGeometry";
import s from "./SemanticPlan.module.css";

interface Props {
  room: RoomMap;
  labels: readonly MapLabel[];
  selected?: string;
  onSelect?: (key: string) => void;
  onClear?: () => void;
  onPoint?: (x: number, z: number) => void;
  onDrawZone?: (x: number, z: number, widthM: number, depthM: number) => void;
  onUpdateZone?: (key: string, x: number, z: number, widthM: number, depthM: number) => void;
  children?: ReactNode;
}

const layer = { floor: 0, zone: 1, object: 2, wall: 3, door: 4, window: 4, opening: 4, section: 5 };

function Shape({ item, unit }: { item: PlanItem; unit: number }) {
  const { kind, x, z, angle, widthM: w, depthM: d, polygon } = item;
  if (polygon) return <polygon points={polygon.map((p) => [p.x, p.z].join(",")).join(" ")} />;
  if (kind === "section" || (kind === "zone" && !(w && d))) {
    return <circle cx={x} cy={z} r={unit * 0.32} />;
  }
  const line = <line x1={-w / 2} x2={w / 2} />;
  return (
    <g
      transform={`translate(${String(x)} ${String(z)}) rotate(${String((angle * 180) / Math.PI)})`}
    >
      {kind === "floor" || kind === "object" || kind === "zone" ? (
        <rect x={-w / 2} y={-d / 2} width={w} height={d} rx={kind === "floor" ? 0 : 0.06} />
      ) : kind === "wall" ? (
        line
      ) : (
        <>
          <line x1={-w / 2} x2={w / 2} className={s.cut} />
          {line}
          {kind === "window" && <line x1={-w / 2} x2={w / 2} className={s.pane} />}
          <path d={`M${String(-w / 2)} -.08v.16 M${String(w / 2)} -.08v.16`} className={s.ends} />
        </>
      )}
    </g>
  );
}

function captions(
  items: PlanItem[],
  selected: string | undefined,
  bounds: ReturnType<typeof planBounds>,
  unit: number,
) {
  function rank(i: PlanItem) {
    if (i.key === selected) return 5;
    if (i.text !== i.defaultText || i.kind === "zone") return 4;
    if (i.kind === "section") return 3;
    if (i.kind === "object") return 2;
    return i.kind === "wall" || i.kind === "floor" ? 0 : 1;
  }
  const placed: { item: PlanItem; x: number; z: number; width: number; size: number }[] = [];
  for (const item of items.toSorted((a, b) => rank(b) - rank(a))) {
    if (!rank(item) || !item.text) continue;
    const size = item.kind === "section" ? unit * 1.22 : unit;
    const width = Math.min(bounds.width * 0.9, (Array.from(item.text).length + 0.6) * size);
    const x = Math.max(
      bounds.left + width / 2,
      Math.min(bounds.left + bounds.width - width / 2, item.x),
    );
    const center =
      item.kind === "object" || item.kind === "floor" || (item.kind === "zone" && item.widthM > 0);
    const z = Math.max(bounds.top + size * 0.8, item.z - (center ? 0 : size * 1.2));
    if (
      placed.some(
        (p) =>
          Math.abs(p.z - z) < (p.size + size) * 0.75 && Math.abs(p.x - x) < (p.width + width) / 2,
      )
    )
      continue;
    placed.push({ item, x, z, width, size });
  }
  return placed;
}

/** Children use the room's XZ plane in metres, with +Z pointing down. */
export function SemanticPlan({
  room,
  labels,
  selected,
  onSelect,
  onClear,
  onPoint,
  onDrawZone,
  onUpdateZone,
  children,
}: Props) {
  const grid = useId();
  const svg = useRef<SVGSVGElement>(null);
  const [viewport, setViewport] = useState<DOMRectReadOnly>();
  useEffect(() => {
    const observer = new ResizeObserver(([entry]) => setViewport(entry?.contentRect));
    if (svg.current) observer.observe(svg.current);
    return () => observer.disconnect();
  }, []);
  const items = useMemo(
    () => planItems(room, labels).sort((a, b) => layer[a.kind] - layer[b.kind]),
    [room, labels],
  );
  const bounds = planBounds(items);
  const { left, top, width, height } = bounds;
  const span = Math.max(width, height);
  const unit =
    viewport?.width && viewport.height
      ? Math.min(span / 22, 14 * Math.max(width / viewport.width, height / viewport.height))
      : span / 42;
  const select = onPoint || onDrawZone ? undefined : onSelect;
  const source =
    onUpdateZone && !onPoint && !onDrawZone
      ? items.find(
          (item) =>
            item.kind === "zone" && item.key === selected && item.widthM > 0 && item.depthM > 0,
        )
      : undefined;
  return (
    <svg
      ref={svg}
      className={s.plan}
      viewBox={[left, top, width, height].join(" ")}
      role={select || onPoint || onDrawZone || source ? "group" : "img"}
      aria-label={room.name + " 平面圖"}
      data-placing={!!onPoint || !!onDrawZone}
      data-drawing={!!onDrawZone}
      onClick={(event) => {
        if (
          select &&
          (event.target === event.currentTarget ||
            event.target === event.currentTarget.querySelector(":scope > rect"))
        )
          onClear?.();
        const matrix = !onDrawZone && onPoint && event.currentTarget.getScreenCTM();
        if (matrix) {
          const point = new DOMPoint(event.clientX, event.clientY).matrixTransform(
            matrix.inverse(),
          );
          onPoint(point.x, point.y);
        }
      }}
    >
      <defs>
        <pattern id={grid} width=".5" height=".5" patternUnits="userSpaceOnUse">
          <path d="M0 .5V0H.5" className={s.grid} />
        </pattern>
      </defs>
      <rect x={left} y={top} width={width} height={height} fill={`url(#${grid})`} />
      {items.map((item) => (
        <g
          key={item.key}
          className={s.shape}
          data-kind={item.kind}
          data-group={item.group}
          data-plan-key={item.key}
          data-selected={selected === item.key}
          role={select ? "button" : undefined}
          aria-pressed={select && selected === item.key}
          aria-label={item.text}
          tabIndex={select ? 0 : undefined}
          onClick={() => select?.(item.key)}
          onKeyDown={(event) => {
            if (select && (event.key === "Enter" || event.key === " ")) {
              event.preventDefault();
              select(item.key);
            }
          }}
        >
          <title>{item.text}</title>
          <Shape item={item} unit={unit} />
        </g>
      ))}
      {captions(items, selected, bounds, unit).map(({ item, x, z, width, size }) => (
        <text
          key={item.key}
          className={s.caption}
          x={x}
          y={z}
          data-selected={selected === item.key}
          data-kind={item.kind}
          data-plan-key={item.key}
          fontSize={size}
          textLength={Array.from(item.text).length * size > width ? width : undefined}
          lengthAdjust="spacingAndGlyphs"
          onClick={() => select?.(item.key)}
          aria-hidden="true"
        >
          {item.text}
        </text>
      ))}
      {children}
      {(onDrawZone ?? source) && (
        <ZoneLayer
          key={room.id + (source?.key ?? "draw")}
          bounds={bounds}
          unit={unit}
          source={source}
          onSelect={select}
          commit={({ x, z, widthM, depthM }) => {
            if (source) onUpdateZone?.(source.key, x, z, widthM, depthM);
            else onDrawZone?.(x, z, widthM, depthM);
          }}
        />
      )}
    </svg>
  );
}
type Point = Pick<PlanItem, "x" | "z">;
type Zone = Pick<PlanItem, "x" | "z" | "widthM" | "depthM">;
type Bounds = ReturnType<typeof planBounds>;
const corners = [
  [-1, -1],
  [1, -1],
  [-1, 1],
  [1, 1],
] as const;
type Corner = (typeof corners)[number];
const minimum = 0.1;

function clamp(n: number, low: number, high: number) {
  return Math.max(low, Math.min(high, n));
}

/** Resizing keeps the opposite corner fixed, including when the pointer crosses it. */
export function dragZone(
  start: Point,
  end: Point,
  bounds: Bounds,
  source?: Zone,
  corner?: Corner,
): Zone {
  function axis(
    origin: number,
    current: number,
    low: number,
    high: number,
    center?: number,
    size?: number,
    side?: number,
  ) {
    if (center === undefined || size === undefined) {
      const edge = clamp(current, low, high);
      return [(origin + edge) / 2, Math.abs(origin - edge)] as const;
    }
    const delta = current - origin;
    if (!side) return [clamp(center + delta, low + size / 2, high - size / 2), size] as const;
    const anchor = center - (side * size) / 2;
    const next = clamp(size + side * delta, minimum, side > 0 ? high - anchor : anchor - low);
    return [anchor + (side * next) / 2, next] as const;
  }
  const { left, top, width, height } = bounds;
  const [x, widthM] = axis(
    start.x,
    end.x,
    left,
    left + width,
    source?.x,
    source?.widthM,
    corner?.[0],
  );
  const [z, depthM] = axis(
    start.z,
    end.z,
    top,
    top + height,
    source?.z,
    source?.depthM,
    corner?.[1],
  );
  return { x, z, widthM, depthM };
}

interface Gesture {
  id: number;
  start: Point;
  corner?: Corner;
  preview: Zone;
}

function pointer(event: PointerEvent<SVGGElement>) {
  const matrix = event.currentTarget.getScreenCTM();
  if (!matrix) return;
  const p = new DOMPoint(event.clientX, event.clientY).matrixTransform(matrix.inverse());
  if (Number.isFinite(p.x) && Number.isFinite(p.y)) return { x: p.x, z: p.y };
}

function ZoneLayer({
  bounds,
  unit,
  source,
  onSelect,
  commit,
}: {
  bounds: Bounds;
  unit: number;
  source?: Zone;
  onSelect?: (key: string) => void;
  commit: (zone: Zone) => void;
}) {
  const [drag, setDrag] = useState<Gesture>();
  const group = useRef<SVGGElement>(null);
  const id = drag?.id;
  useEffect(() => {
    if (id === undefined) return;
    const cancel = (event: KeyboardEvent) => {
      if (event.key !== "Escape") return;
      if (group.current?.hasPointerCapture(id)) group.current.releasePointerCapture(id);
      setDrag(undefined);
    };
    window.addEventListener("keydown", cancel);
    return () => window.removeEventListener("keydown", cancel);
  }, [id]);

  function begin(event: PointerEvent<SVGGElement>, corner?: Corner) {
    if (drag || !event.isPrimary || event.button !== 0) return;
    const start = pointer(event);
    if (!start) return;
    group.current?.setPointerCapture(event.pointerId);
    setDrag({
      id: event.pointerId,
      start,
      corner,
      preview: dragZone(start, start, bounds, source, corner),
    });
  }

  function update(event: PointerEvent<SVGGElement>, finish: boolean) {
    if (drag?.id !== event.pointerId) return;
    const end = pointer(event);
    if (!end) return;
    const preview = dragZone(drag.start, end, bounds, source, drag.corner);
    if (!finish) {
      setDrag({ ...drag, preview });
      return;
    }
    setDrag(undefined);
    if (Math.hypot(end.x - drag.start.x, end.z - drag.start.z) < unit * 0.2) {
      // A tap through the move handle should still select furniture inside the zone.
      if (source && !drag.corner && onSelect) {
        const svg = event.currentTarget.ownerSVGElement;
        for (const element of document.elementsFromPoint(event.clientX, event.clientY)) {
          const hit = element.closest<SVGElement>("[data-plan-key]");
          if (hit?.dataset.planKey && hit.ownerSVGElement === svg) {
            onSelect(hit.dataset.planKey);
            break;
          }
        }
      }
      return;
    }
    if (preview.widthM < minimum || preview.depthM < minimum) return;
    commit(preview);
  }

  const zone = drag?.preview ?? source;
  const w = zone?.widthM ?? 0;
  const d = zone?.depthM ?? 0;
  const left = zone ? zone.x - w / 2 : bounds.left;
  const top = zone ? zone.z - d / 2 : bounds.top;
  const captionWidth = Math.min(bounds.width, unit * 10);
  const captionX = clamp(
    zone?.x ?? 0,
    bounds.left + captionWidth / 2,
    bounds.left + bounds.width - captionWidth / 2,
  );
  const captionZ = top - bounds.top >= unit * 2.3 ? top - unit * 1.3 : top + unit * 1.3;
  return (
    <g
      ref={group}
      className={s.zoneLayer}
      data-dragging={!!drag}
      onPointerMove={(e) => update(e, false)}
      onPointerUp={(e) => update(e, true)}
      onLostPointerCapture={(e) => {
        if (e.pointerId === id) setDrag(undefined);
      }}
      onPointerCancel={(e) => {
        if (e.pointerId === id) setDrag(undefined);
      }}
    >
      <g onPointerDown={(e) => begin(e)} className={source ? s.move : s.draw}>
        <rect
          x={source ? left : bounds.left}
          y={source ? top : bounds.top}
          width={source ? w : bounds.width}
          height={source ? d : bounds.height}
          fill="transparent"
        />
      </g>
      {zone && (
        <>
          <rect
            className={s.outline}
            x={left}
            y={top}
            width={w}
            height={d}
            data-valid={w >= minimum && d >= minimum}
          />
          {corners.map((corner, i) => {
            const [sx, sz] = corner;
            const cx = zone.x + (sx * w) / 2;
            const cy = zone.z + (sz * d) / 2;
            const r = Math.min(unit * 0.37, w * 0.22, d * 0.22);
            return (
              <g
                key={i}

                style={{ cursor: sx === sz ? "nwse-resize" : "nesw-resize" }}
                onPointerDown={(e) => begin(e, corner)}
              >
                <circle
                  cx={cx}
                  cy={cy}
                  r={Math.min(unit * 1.15, w * 0.4, d * 0.4)}
                  fill="transparent"
                />
                <circle cx={cx} cy={cy} r={r} className={s.knob} />
              </g>
            );
          })}
          {drag && (
            <g className={s.readout}>
              <rect
                x={captionX - captionWidth / 2}
                y={captionZ - unit * 0.88}
                width={captionWidth}
                height={unit * 1.76}
                rx={unit * 0.38}
              />
              <text x={captionX} y={captionZ} fontSize={unit * 0.92}>
                {w < minimum || d < minimum
                  ? "最短邊 0.10 m"
                  : w.toFixed(2) + " × " + d.toFixed(2) + " m"}
              </text>
            </g>
          )}
        </>
      )}
    </g>
  );
}
