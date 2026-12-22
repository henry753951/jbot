import { useEffect, useMemo, useState, useSyncExternalStore } from "react";

import {
  InferenceBackend,
  type BoundingBox,
  type Detections,
} from "../../gen/proto/jbot/v1/perception_pb";
import { TrackingState, type PhonePose } from "../../gen/proto/jbot/v1/spatial_pb";
import { topics, unixNsToMs, useHubClock, useTopicListener, useTopicSelector } from "../../sync";
import { usePresence } from "../../ui/presence";
import { ThumbnailIndex } from "./thumbnails";

export interface Sighting {
  key: string;
  x: number;
  z: number;
  label: string;
  confidence: number;
  photo?: string;
  /** Capture time on the hub clock. */
  atMs: number;
}

interface Snapshot {
  phone?: { x: number; z: number };
  sightings: readonly Sighting[];
}

const empty: Snapshot = { sightings: [] };
const ttlMs = 60_000;
const maxSightings = 100;

function fresh(atMs: number, now: number, limit: number) {
  // Allow a little clock skew between independent estimates of hub time.
  return atMs > 0 && now - atMs >= -200 && now - atMs <= limit;
}

export class SightingHistory {
  readonly #room: string;
  #pose?: PhonePose;
  #sightings: readonly Sighting[] = [];

  constructor(room: string) {
    this.#room = room;
  }

  pose(sample: PhonePose) {
    if (this.#pose && sample.capturedAtUnixNs < this.#pose.capturedAtUnixNs) return;
    if (sample.roomId !== this.#room) this.#sightings = [];
    this.#pose = sample;
  }

  #phone(now: number) {
    const pose = this.#pose;
    const p = pose?.pose?.position;
    if (
      !p ||
      !Number.isFinite(p.x) ||
      !Number.isFinite(p.z) ||
      pose.roomId !== this.#room ||
      pose.tracking !== TrackingState.TRACKING ||
      !fresh(unixNsToMs(pose.capturedAtUnixNs), now, 1000)
    )
      return;
    return p;
  }

  observe(frame: Detections, now: number) {
    const atMs = unixNsToMs(frame.capturedAtUnixNs);
    if (
      frame.roomId !== this.#room ||
      !this.#phone(now) ||
      !fresh(atMs, now, 2000) ||
      atMs <= (this.#sightings[0]?.atMs ?? 0)
    )
      return;
    const previous = this.#sightings.filter((s) => now - s.atMs < ttlMs);
    const next = new Map<string, Sighting>();
    const targets = new Map<Sighting, BoundingBox>();
    for (const [
      index,
      { position, label, confidence, trackId, box },
    ] of frame.detections.entries()) {
      if (
        !position ||
        !label.trim() ||
        !Number.isFinite(position.x) ||
        !Number.isFinite(position.z) ||
        !(confidence >= 0 && confidence <= 1)
      )
        continue;
      const { x, z } = position;
      let key = "track:" + String(trackId);
      if (!trackId) {
        key = [frame.capturedAtUnixNs, index].join(":");
        // One prior sighting may explain at most one detection in this frame.
        let nearest = 0.35;
        for (const prior of previous) {
          if (prior.label !== label || next.has(prior.key) || prior.key.startsWith("track:"))
            continue;
          const distance = Math.hypot(x - prior.x, z - prior.z);
          if (distance < nearest) {
            nearest = distance;
            key = prior.key;
          }
        }
      }
      const prior = next.get(key);
      if (!prior || prior.confidence < confidence) {
        if (prior) targets.delete(prior);
        const sighting = { key, x, z, label, confidence, atMs };
        next.set(key, sighting);
        if (box && targets.size < 8) targets.set(sighting, box);
      }
      if (next.size === maxSightings) break;
    }
    if (next.size)
      this.#sightings = [...next.values(), ...previous.filter((s) => !next.has(s.key))].slice(
        0,
        maxSightings,
      );
    return targets;
  }

  snapshot(now: number): Snapshot {
    const firstExpired = this.#sightings.findIndex((s) => now - s.atMs >= ttlMs);
    if (firstExpired >= 0) this.#sightings = this.#sightings.slice(0, firstExpired);
    return { phone: this.#phone(now), sightings: this.#sightings };
  }
}

function subscribeVisibility(change: () => void) {
  document.addEventListener("visibilitychange", change);
  return () => document.removeEventListener("visibilitychange", change);
}

export function useSightings(roomId: string, photos = false): Snapshot {
  const clock = useHubClock();
  const session = usePresence().phone?.connectedAtUnixNs;
  const history = useMemo(
    () => (session !== undefined && roomId ? new SightingHistory(roomId) : undefined),
    [roomId, session],
  );
  const visible = useSyncExternalStore(
    subscribeVisibility,
    () => document.visibilityState === "visible",
  );
  const remote = useTopicSelector(
    topics.perceptionConfig,
    (config) => config?.backend === InferenceBackend.REMOTE,
    { isSubscribed: photos && visible && !!history },
  );
  const photoSession = photos && remote && visible && clock ? history : undefined;
  const index = useMemo(() => photoSession && new ThumbnailIndex(), [photoSession]);
  useEffect(() => () => index?.clear(), [index]);
  useTopicListener(
    topics.cameraFrame,
    (frame) => {
      if (clock) index?.offer(frame, clock.now());
    },
    { isSubscribed: !!index, replayLatest: false },
  );
  const [display, setDisplay] = useState<{
    history: SightingHistory;
    data: Snapshot;
    index?: ThumbnailIndex;
    decorated?: Snapshot;
  }>();
  const options = { isSubscribed: !!history, replayLatest: false };
  useTopicListener(
    topics.spatialPhonePose,
    (pose) => {
      history?.pose(pose);
      if (pose.roomId !== roomId) index?.clear();
    },
    options,
  );
  useTopicListener(
    topics.perceptionLocatedDetections,
    (frame) => {
      if (!clock) return;
      const targets = history?.observe(frame, clock.now());
      if (targets) index?.request(frame, targets, clock);
    },
    options,
  );
  useEffect(() => {
    if (!clock || !history) return;
    const timer = setInterval(() => {
      const now = clock.now();
      const data = history.snapshot(now);
      index?.expire(now);
      const decorated = index && { phone: data.phone, sightings: index.decorate(data.sightings) };
      setDisplay((prior) =>
        prior?.history === history &&
        prior.index === index &&
        prior.data.phone === data.phone &&
        prior.data.sightings === data.sightings &&
        (!decorated || decorated.sightings.every((s, i) => prior.decorated?.sightings[i] === s))
          ? prior
          : { history, data, index, decorated },
      );
    }, 125);
    return () => clearInterval(timer);
  }, [clock, history, index]);
  if (!clock || !display || display.history !== history) return empty;
  return display.index === index && display.decorated ? display.decorated : display.data;
}
