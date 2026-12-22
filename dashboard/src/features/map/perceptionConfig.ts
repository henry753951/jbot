import { create } from "@bufbuild/protobuf";
import type { MessageInitShape } from "@bufbuild/protobuf";

import type { Peer } from "../../gen/proto/jbot/v1/hub_pb";
import { InferenceBackend, PerceptionConfigSchema } from "../../gen/proto/jbot/v1/perception_pb";
import type { PerceptionConfig } from "../../gen/proto/jbot/v1/perception_pb";
import { Role } from "../../sync";

/** The service's defaults (`default_config` in `inference/`), shown for zero fields. */
export const DEFAULT_CONFIDENCE = 0.4;
export const DEFAULT_FRAME_MAX_SIDE = 640;
export const DEFAULT_FRAME_QUALITY = 0.7;

/** YOLO26 detection models the inference service accepts, smallest first. */
export const SERVER_MODELS = ["yolo26n", "yolo26s", "yolo26m", "yolo26l", "yolo26x"] as const;

/** Frame sizes offered for `frame_max_side`; the phone scales its picture to fit. */
export const FRAME_SIDES = [320, 480, 640, 960] as const;

export type BackendChoice = "off" | "on-device" | "server";

export function backendChoice(backend: InferenceBackend | undefined): BackendChoice {
  switch (backend) {
    case InferenceBackend.ON_DEVICE:
      return "on-device";
    case InferenceBackend.REMOTE:
      return "server";
    default:
      return "off";
  }
}

export function backendOf(choice: BackendChoice): InferenceBackend {
  switch (choice) {
    case "on-device":
      return InferenceBackend.ON_DEVICE;
    case "server":
      return InferenceBackend.REMOTE;
    case "off":
      return InferenceBackend.OFF;
  }
}

/**
 * The inference service on the hub, if one is connected: a `service` peer
 * named by `jbot-inference` ("inference"). Other services, such as a pilot,
 * do not run detection.
 */
export function inferenceService(peers: readonly Peer[]): Peer | undefined {
  return peers.find((peer) => peer.role === Role.SERVICE && peer.name.startsWith("inference"));
}

/**
 * `current` with `change` applied, every other field kept: `perception/config`
 * is one retained message, so an edit republishes all of it. Before anyone
 * has published one, the edit starts from the service's defaults.
 */
export function editedConfig(
  current: PerceptionConfig | undefined,
  change: Partial<
    Pick<
      PerceptionConfig,
      | "backend"
      | "model"
      | "confidenceThreshold"
      | "maxFps"
      | "onDeviceMaxFps"
      | "frameMaxSide"
      | "frameQuality"
    >
  >,
): MessageInitShape<typeof PerceptionConfigSchema> {
  const base =
    current ??
    create(PerceptionConfigSchema, {
      backend: InferenceBackend.OFF,
      confidenceThreshold: DEFAULT_CONFIDENCE,
      maxFps: 10,
      frameMaxSide: DEFAULT_FRAME_MAX_SIDE,
      frameQuality: DEFAULT_FRAME_QUALITY,
    });
  return { ...base, ...change };
}

function positiveOr(value: number | undefined, fallback: number): number {
  return value !== undefined && value > 0 ? value : fallback;
}

/** The values in effect, with the service's meaning of zero filled in. */
export function effectiveConfig(config: PerceptionConfig | undefined) {
  return {
    backend: backendChoice(config?.backend),
    /** Empty: the service's `--model`. */
    model: config?.model ?? "",
    confidence: positiveOr(config?.confidenceThreshold, DEFAULT_CONFIDENCE),
    /** Zero: as fast as frames arrive. */
    maxFps:
      config?.backend === InferenceBackend.ON_DEVICE
        ? Math.min(config.onDeviceMaxFps || 20, 30)
        : Math.min(config?.maxFps ?? 0, 15),
    frameMaxSide: positiveOr(config?.frameMaxSide, DEFAULT_FRAME_MAX_SIDE),
  };
}

export interface Notice {
  title: string;
  description: string;
}

/**
 * Why the camera card shows no picture, or undefined while it shows one: the
 * card's single empty state, most fundamental cause first.
 */
export function pictureNotice({
  isConnected,
  backend,
  hasPicture,
  problem,
  isPhoneOnline,
}: {
  isConnected: boolean;
  backend: BackendChoice;
  hasPicture: boolean;
  problem: "heic-unsupported" | "undecodable" | undefined;
  isPhoneOnline: boolean;
}): Notice | undefined {
  if (!isConnected) {
    return {
      title: "Not connected to the hub",
      description: "The picture comes back when the dashboard reconnects.",
    };
  }
  if (problem === "heic-unsupported") {
    return {
      title: "HEIC not supported in this browser",
      description: "Switch the phone's frame format to JPEG, or open the dashboard in Safari.",
    };
  }
  if (hasPicture) return undefined;
  if (problem === "undecodable") {
    return {
      title: "Cannot show the picture",
      description: "This browser could not decode the phone's frames.",
    };
  }
  switch (backend) {
    case "off":
      return {
        title: "Detection is off",
        description: "The phone sends its picture only while detection runs on the server.",
      };
    case "on-device":
      return {
        title: "Video off · on-device",
        description: "The phone sends its picture only while detection runs on the server.",
      };
    case "server":
      return isPhoneOnline
        ? { title: "Waiting for the camera", description: "No picture from the phone yet." }
        : { title: "Phone offline", description: "The picture appears when the phone connects." };
  }
}
