import { lazy, Suspense, useEffect, useRef, useState, useSyncExternalStore } from "react";
import { Card } from "@astryxdesign/core/Card";
import { InfoTip } from "@astryxdesign/core/InfoTip";
import { Icon } from "@astryxdesign/core/Icon";
import { IconButton } from "@astryxdesign/core/IconButton";
import { Popover } from "@astryxdesign/core/Popover";
import { Spinner } from "@astryxdesign/core/Spinner";
import { Text } from "@astryxdesign/core/Text";
import { useTheme } from "@astryxdesign/core/theme";
import { Tooltip } from "@astryxdesign/core/Tooltip";
import { Maximize2, Minimize2, SlidersHorizontal } from "lucide-react";

import type { Detections } from "../../gen/proto/jbot/v1/perception_pb";
import {
  topics,
  unixNsToMs,
  useConnectionState,
  useHubClock,
  useTopic,
  useTopicListener,
} from "../../sync";
import { usePresence } from "../../ui/presence";
import type { CameraPicture } from "./cameraPicture";
import { measureSince } from "./cameraPicture";
import {
  boxRect,
  containRect,
  detectionLabel,
  labelRect,
  pictureWithDetections,
  STALE_RESULT_MS,
} from "./detectionOverlay";
import { backendChoice, inferenceService, pictureNotice } from "./perceptionConfig";
import { RateMeter } from "./rateMeter";
import styles from "./CameraCard.module.css";

// Loaded with the popover: its selectors are otherwise unused at startup.
const PerceptionSettings = lazy(() =>
  import("./PerceptionSettings").then(({ PerceptionSettings }) => ({
    default: PerceptionSettings,
  })),
);

const BACKEND_NAMES = { off: "Off", "on-device": "On-device", server: "Server" } as const;

const READOUT_REFRESH_MS = 1_000;

interface Readout {
  text: string;
  details: string;
}

/** The newest detections and arrival rates (on `performance.now()`), for the overlay and the readout. */
interface Results {
  latest: Detections | undefined;
  readonly meter: RateMeter;
  readonly pictures: RateMeter;
}

function readout(results: Results, nowMs: number): Readout | undefined {
  const rate = results.meter.summary(nowMs);
  const pictures = results.pictures.summary(nowMs);
  const latest = results.latest;
  const pictureRate = pictures === undefined ? "" : `Picture ${pictures.perSecond.toFixed(0)} fps.`;
  if (rate === undefined || latest === undefined) {
    return pictures === undefined
      ? undefined
      : {
          text: `${pictures.perSecond.toFixed(0)} fps`,
          details: `No detection results. ${pictureRate}`,
        };
  }
  const latency = rate.medianValue === undefined ? "" : ` · ${rate.medianValue.toFixed(0)} ms`;
  const model = latest.model === "" ? "" : ` ${latest.model}`;
  return {
    text: `${rate.perSecond.toFixed(rate.perSecond < 10 ? 1 : 0)} fps${latency}`,
    details: [
      `${BACKEND_NAMES[backendChoice(latest.backend)]}${model}: results per second and capture-to-result latency on the hub clock, median over 2 s; inference ${latest.inferenceMs.toFixed(0)} ms.`,
      pictureRate,
    ].join(" "),
  };
}

interface CameraCardProps {
  picture: CameraPicture;
}

/**
 * The phone's camera picture with the newest detections drawn over it, small
 * in a corner of the room view and expandable, with the perception settings
 * behind a button. Drawn on a canvas straight from the shared decoded bitmap,
 * so a frame never renders React.
 */
export function CameraCard({ picture }: CameraCardProps) {
  const isConnected = useConnectionState() === "connected";
  const presence = usePresence();
  const config = useTopic(topics.perceptionConfig);
  const hubClock = useHubClock();
  const { token } = useTheme();
  const [isExpanded, setIsExpanded] = useState(false);
  const [info, setInfo] = useState<Readout | undefined>(undefined);
  const hasPicture = useSyncExternalStore(
    (onChange) => picture.subscribe(onChange),
    () => picture.picture !== undefined,
  );
  const problem = useSyncExternalStore(
    (onChange) => picture.subscribe(onChange),
    () => picture.problem,
  );
  const canvas = useRef<HTMLCanvasElement>(null);
  const frame = useRef<HTMLDivElement>(null);
  const results = useRef<Results>({
    latest: undefined,
    meter: new RateMeter(),
    pictures: new RateMeter(),
  });
  const draw = useRef<() => void>(() => undefined);
  // Read by the drawing loop, which should not restart whenever the estimate improves.
  const clock = useRef(hubClock);
  useEffect(() => {
    clock.current = hubClock;
  }, [hubClock]);

  useTopicListener(topics.perceptionDetections, (detections) => {
    const capturedAtMs = unixNsToMs(detections.capturedAtUnixNs);
    const latencyMs = hubClock === undefined ? undefined : hubClock.now() - capturedAtMs;
    results.current.latest = detections;
    results.current.meter.add(performance.now(), latencyMs);
    draw.current();
  });

  const boxColor = token("--color-data-yellow-2");
  const labelInk = token("--color-data-gray-5");
  useEffect(() => {
    const element = canvas.current;
    const context = element?.getContext("2d");
    if (!element || !context) return;
    let scheduled = 0;
    let staleTimer: ReturnType<typeof setTimeout> | undefined;
    let fontPx = 12;
    let fontFamily = "sans-serif";
    let shownSize = "";
    let candidateSize = "";
    let sizeVotes = 0;

    const paint = () => {
      scheduled = 0;
      const startedAt = performance.now();
      context.clearRect(0, 0, element.width, element.height);
      const latest = results.current.latest;
      const chosen = pictureWithDetections(
        picture.recent,
        latest && {
          frameId: latest.frameId,
          capturedAtMs: unixNsToMs(latest.capturedAtUnixNs),
          detections: latest.detections,
        },
        clock.current?.now() ?? Date.now(),
      );
      if (chosen === undefined) return;
      const { picture: shown, detections } = chosen;
      // The frame takes the pictures' shape, but only once it has held for a
      // few pictures, so a source mixing shapes does not make the card jump;
      // the odd picture out is letterboxed.
      const size = `${String(shown.width)} / ${String(shown.height)}`;
      sizeVotes = size === candidateSize ? sizeVotes + 1 : 1;
      candidateSize = size;
      if (size !== shownSize && (shownSize === "" || sizeVotes >= 3)) {
        shownSize = size;
        frame.current?.style.setProperty("--picture-aspect", size);
      }
      const area = containRect(shown.width / shown.height, element);
      context.drawImage(shown.bitmap, area.x, area.y, area.width, area.height);
      const scale = window.devicePixelRatio;
      context.lineWidth = 2 * scale;
      // Labels shrink with a small picture (a thumbnail, a letterboxed odd
      // shape), down to three quarters of the text size, so they do not bury it.
      const labelPx = Math.round(Math.max(fontPx * 0.75, Math.min(fontPx, area.width / 18)));
      context.font = `${String(labelPx)}px ${fontFamily}`;
      context.textBaseline = "top";
      for (const detection of detections) {
        if (detection.box === undefined) continue;
        const box = boxRect(detection.box, area);
        context.strokeStyle = boxColor;
        context.strokeRect(box.x, box.y, box.width, box.height);
        const label = detectionLabel(detection);
        const pad = 3 * scale;
        const tag = labelRect({ ...box, x: box.x - context.lineWidth / 2 }, area, {
          width: context.measureText(label).width + pad * 2,
          height: labelPx + pad * 2,
        });
        context.fillStyle = boxColor;
        context.fillRect(tag.x, tag.y, tag.width, tag.height);
        context.fillStyle = labelInk;
        context.fillText(label, tag.x + pad, tag.y + pad);
      }
      // Clear the boxes once they go stale, even if nothing else arrives.
      clearTimeout(staleTimer);
      if (detections.length > 0) staleTimer = setTimeout(request, STALE_RESULT_MS);
      measureSince("camera card: draw", startedAt);
    };
    const request = () => {
      scheduled ||= requestAnimationFrame(paint);
    };
    const resize = () => {
      const scale = window.devicePixelRatio;
      element.width = Math.round(element.clientWidth * scale);
      element.height = Math.round(element.clientHeight * scale);
      const style = getComputedStyle(element);
      fontPx = parseFloat(style.fontSize) * scale;
      fontFamily = style.fontFamily;
      request();
    };
    draw.current = request;
    const observer = new ResizeObserver(resize);
    observer.observe(element);
    const unsubscribe = picture.subscribe(() => {
      if (picture.picture !== undefined) results.current.pictures.add(performance.now());
      request();
    });
    return () => {
      draw.current = () => undefined;
      unsubscribe();
      observer.disconnect();
      cancelAnimationFrame(scheduled);
      clearTimeout(staleTimer);
    };
  }, [picture, boxColor, labelInk]);

  useEffect(() => {
    const timer = setInterval(() => {
      const next = readout(results.current, performance.now());
      setInfo((previous) =>
        previous?.text === next?.text && previous?.details === next?.details ? previous : next,
      );
    }, READOUT_REFRESH_MS);
    return () => clearInterval(timer);
  }, []);

  const backend = backendChoice(config?.backend);
  const notice = pictureNotice({
    isConnected,
    backend,
    hasPicture,
    problem,
    isPhoneOnline: presence.phone !== undefined,
  });
  const hasServer = inferenceService(presence.peers) !== undefined;

  return (
    <div
      className={styles.camera}
      data-expanded={isExpanded || undefined}
      data-idle={notice !== undefined || undefined}
    >
      <Card elevation="low" padding={0} className={styles.card}>
        <div className={styles.header}>
          <Text type="label">Camera</Text>
          <span className={styles.readout}>
            {isConnected && info !== undefined && (
              <Tooltip content={info.details}>
                <Text type="supporting" color="secondary" hasTabularNumbers maxLines={1}>
                  {info.text}
                </Text>
              </Tooltip>
            )}
          </span>
          <Popover
            label="Perception settings"
            placement="above"
            alignment="start"
            width={300}
            content={
              <Suspense fallback={<Spinner size="sm" aria-label="Loading settings" />}>
                <PerceptionSettings
                  config={config}
                  hasServer={hasServer}
                  isConnected={isConnected}
                />
              </Suspense>
            }
          >
            <IconButton
              label="Perception settings"
              tooltip="Perception settings"
              icon={<Icon icon={SlidersHorizontal} />}
              variant="ghost"
              size="sm"
            />
          </Popover>
          {(notice === undefined || isExpanded) && (
            <IconButton
              label={isExpanded ? "Shrink picture" : "Enlarge picture"}
              tooltip={isExpanded ? "Shrink picture" : "Enlarge picture"}
              icon={<Icon icon={isExpanded ? Minimize2 : Maximize2} />}
              variant="ghost"
              size="sm"
              onClick={() => setIsExpanded(!isExpanded)}
            />
          )}
        </div>
        <div ref={frame} className={styles.frame} hidden={notice !== undefined}>
          <canvas
            ref={canvas}
            className={styles.picture}
            role="img"
            aria-label="Phone camera picture with detected objects outlined"
          />
        </div>
        {notice !== undefined && (
          <div className={styles.notice}>
            <Text type="supporting" color="secondary">
              {notice.title}
            </Text>
            <InfoTip label="Camera status" content={notice.description} />
          </div>
        )}
      </Card>
    </div>
  );
}
