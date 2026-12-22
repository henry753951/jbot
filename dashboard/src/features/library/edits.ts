import { create, equals } from "@bufbuild/protobuf";
import { MathUtils } from "three";
import { Vector3Schema } from "../../gen/proto/jbot/v1/common_pb";
import { MapLabelSchema, type MapLabel } from "../../gen/proto/jbot/v1/spatial_pb";

export interface AnnotationValues {
  title: string;
  labels: readonly MapLabel[];
}

export interface Draft {
  base: AnnotationValues;
  values: AnnotationValues;
  past: AnnotationValues[];
  future: AnnotationValues[];
  typing?: string;
}

export function sameValues(a: AnnotationValues, b: AnnotationValues) {
  return (
    a.title === b.title &&
    a.labels.length === b.labels.length &&
    a.labels.every(
      (label, i) => b.labels[i] !== undefined && equals(MapLabelSchema, label, b.labels[i]),
    )
  );
}

export function record(
  draft: Draft | undefined,
  saved: AnnotationValues,
  values: AnnotationValues,
  typing?: string,
): Draft | undefined {
  const previous = draft?.values ?? saved;
  if (sameValues(previous, values)) return draft;
  const past = draft?.past ?? [];
  return {
    base: draft?.base ?? saved,
    values,
    typing,
    past: typing && typing === draft?.typing ? past : [...past.slice(-49), previous],
    future: [],
  };
}

export function step(draft: Draft, direction: "undo" | "redo"): Draft {
  const undo = direction === "undo";
  const from = undo ? draft.past : draft.future;
  const values = from.at(-1);
  if (!values) return draft;
  return {
    base: draft.base,
    values,
    past: undo ? from.slice(0, -1) : [...draft.past, draft.values],
    future: undo ? [...draft.future, draft.values] : from.slice(0, -1),
  };
}

export function editLabel(labels: readonly MapLabel[], key: string, value?: MapLabel) {
  if (!value) return labels.filter((label) => label.key !== key);
  return labels.some((label) => label.key === key)
    ? labels.map((label) => (label.key === key ? value : label))
    : [...labels, value];
}

// Keep dimensions at wire precision so saved areas compare equal after reconnect.
export function area(x: number, z: number, widthM: number, depthM: number, original?: MapLabel) {
  return {
    ...(original ?? create(MapLabelSchema, { key: "zone:" + MathUtils.generateUUID() })),
    center: create(Vector3Schema, { x: Math.fround(x), z: Math.fround(z) }),
    widthM: Math.fround(widthM),
    depthM: Math.fround(depthM),
  };
}
