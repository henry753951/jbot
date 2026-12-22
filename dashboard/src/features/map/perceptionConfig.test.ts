import { create } from "@bufbuild/protobuf";
import { describe, expect, it } from "vitest";

import { PeerSchema } from "../../gen/proto/jbot/v1/hub_pb";
import { InferenceBackend, PerceptionConfigSchema } from "../../gen/proto/jbot/v1/perception_pb";
import { Role } from "../../sync";
import {
  backendChoice,
  backendOf,
  editedConfig,
  effectiveConfig,
  inferenceService,
  pictureNotice,
} from "./perceptionConfig";

const config = create(PerceptionConfigSchema, {
  backend: InferenceBackend.REMOTE,
  model: "yolo26s",
  confidenceThreshold: 0.5,
  maxFps: 5,
  frameMaxSide: 480,
  frameQuality: 0.6,
});

describe("editing perception/config", () => {
  it("changes one field and keeps the rest of the retained message", () => {
    const edited = create(
      PerceptionConfigSchema,
      editedConfig(config, { confidenceThreshold: 0.3 }),
    );
    expect(edited).toEqual(create(PerceptionConfigSchema, { ...config, confidenceThreshold: 0.3 }));
  });

  it("starts from the service's defaults when nobody has published one", () => {
    const edited = create(
      PerceptionConfigSchema,
      editedConfig(undefined, { backend: InferenceBackend.ON_DEVICE }),
    );
    expect(edited.backend).toBe(InferenceBackend.ON_DEVICE);
    expect(effectiveConfig(edited)).toMatchObject({
      confidence: 0.4,
      frameMaxSide: 640,
      model: "",
    });
    expect(edited.frameQuality).toBeCloseTo(0.7);
  });

  it("keeps local inference independent from image upload", () => {
    const local = create(
      PerceptionConfigSchema,
      editedConfig(config, { backend: InferenceBackend.ON_DEVICE }),
    );
    expect(effectiveConfig(local).maxFps).toBe(20);
    const faster = create(PerceptionConfigSchema, editedConfig(local, { onDeviceMaxFps: 30 }));
    expect(effectiveConfig(faster).maxFps).toBe(30);
    expect(faster.maxFps).toBe(5);
  });

  it("reads zero fields as the service does", () => {
    expect(effectiveConfig(create(PerceptionConfigSchema))).toEqual({
      backend: "off",
      model: "",
      confidence: 0.4,
      maxFps: 0,
      frameMaxSide: 640,
    });
  });

  it("round-trips the backend through the three choices", () => {
    for (const choice of ["off", "on-device", "server"] as const) {
      expect(backendChoice(backendOf(choice))).toBe(choice);
    }
    expect(backendChoice(InferenceBackend.UNSPECIFIED)).toBe("off");
  });
});

describe("server availability", () => {
  const peer = (role: Role, name: string) => create(PeerSchema, { role, name });

  it("is the inference service among the hub's peers", () => {
    expect(inferenceService([peer(Role.PHONE, "phone"), peer(Role.SERVICE, "inference")])).toEqual(
      peer(Role.SERVICE, "inference"),
    );
  });

  it("is not some other service, nor a non-service named inference", () => {
    expect(
      inferenceService([peer(Role.SERVICE, "pilot"), peer(Role.DASHBOARD, "inference")]),
    ).toBeUndefined();
  });
});

describe("the camera card's one empty state", () => {
  const live = {
    isConnected: true,
    backend: "server" as const,
    hasPicture: true,
    problem: undefined,
    isPhoneOnline: true,
  };

  it("is absent while a picture shows", () => {
    expect(pictureNotice(live)).toBeUndefined();
  });

  it("puts a lost hub connection first", () => {
    expect(pictureNotice({ ...live, isConnected: false, hasPicture: false })?.title).toBe(
      "Not connected to the hub",
    );
  });

  it("names HEIC when the browser cannot decode it", () => {
    expect(pictureNotice({ ...live, problem: "heic-unsupported" })?.description).toMatch(/JPEG/);
  });

  it("says why there is no picture for each backend", () => {
    const without = { ...live, hasPicture: false };
    expect(pictureNotice({ ...without, backend: "off" })?.title).toBe("Detection is off");
    expect(pictureNotice({ ...without, backend: "on-device" })?.title).toMatch(/on-device/);
    expect(pictureNotice(without)?.title).toBe("Waiting for the camera");
    expect(pictureNotice({ ...without, isPhoneOnline: false })?.title).toBe("Phone offline");
  });
});
