import { create, fromBinary, toBinary } from "@bufbuild/protobuf";
import type { MessageInitShape } from "@bufbuild/protobuf";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { StartCalibrationSchema } from "../gen/proto/jbot/v1/calibration_pb";
import { DriveParamsSchema } from "../gen/proto/jbot/v1/drive_pb";
import { CloseCode, FrameSchema, Role } from "../gen/proto/jbot/v1/sync_pb";
import type { Call, Frame, Publish, TimeSync } from "../gen/proto/jbot/v1/sync_pb";
import { topics } from "../gen/topics";
import { unixMsToNs, unixNsToMs } from "./hubClock";
import {
  CALL_TIMEOUT_MS,
  CallError,
  MAX_UNANSWERED_TIME_SYNCS,
  SyncClient,
  TIME_SYNC_INTERVAL_MS,
} from "./SyncClient";
import type { SyncSocket } from "./SyncClient";

type BodyCase = NonNullable<Frame["body"]["case"]>;
type BodyValue<Case extends BodyCase> = Extract<Frame["body"], { case: Case }>["value"];

class FakeSocket implements SyncSocket {
  binaryType: BinaryType = "blob";
  onopen: ((event: Event) => void) | null = null;
  onmessage: ((event: MessageEvent) => void) | null = null;
  onclose: ((event: CloseEvent) => void) | null = null;
  readonly sent: Frame[] = [];
  isClosed = false;

  constructor(readonly url: string) {}

  send(data: Uint8Array<ArrayBuffer>): void {
    this.sent.push(fromBinary(FrameSchema, data));
  }

  close(): void {
    this.isClosed = true;
  }

  acceptConnection(): void {
    this.onopen?.(new Event("open"));
  }

  drop(code = 1006): void {
    this.onclose?.(Object.assign(new Event("close"), { code }) as CloseEvent);
  }

  receive(frame: MessageInitShape<typeof FrameSchema>): void {
    const bytes = toBinary(FrameSchema, create(FrameSchema, frame));
    const data = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
    this.onmessage?.(new MessageEvent("message", { data }));
  }

  receivePublish(topic: string, seq: bigint, payload: Uint8Array): void {
    this.receive({ body: { case: "publish", value: { topic, seq, payload } } });
  }

  sentBodies<Case extends BodyCase>(bodyCase: Case): BodyValue<Case>[] {
    return this.sent.flatMap<BodyValue<Case>>((frame) =>
      frame.body.case === bodyCase ? [frame.body.value as BodyValue<Case>] : [],
    );
  }

  lastSent<Case extends BodyCase>(bodyCase: Case): BodyValue<Case> {
    const body = this.sentBodies(bodyCase).at(-1);
    if (body === undefined) throw new Error(`no ${bodyCase} frame was sent`);
    return body;
  }
}

const HUB_URL = "ws://hub.test/sync";

function driveParams(maxDuty: number): Uint8Array {
  return toBinary(DriveParamsSchema, create(DriveParamsSchema, { maxDuty }));
}

describe("SyncClient", () => {
  let sockets: FakeSocket[];
  let client: SyncClient;

  function lastSocket(): FakeSocket {
    const socket = sockets.at(-1);
    if (socket === undefined) throw new Error("no socket was opened");
    return socket;
  }

  beforeEach(() => {
    vi.useFakeTimers();
    sockets = [];
    client = new SyncClient({
      url: HUB_URL,
      clientName: "test",
      initialRetryDelayMs: 100,
      maxRetryDelayMs: 400,
      createSocket: (url) => {
        const socket = new FakeSocket(url);
        sockets.push(socket);
        return socket;
      },
    });
  });

  afterEach(() => {
    client.close();
    vi.useRealTimers();
  });

  it("introduces itself as the dashboard and subscribes to watched topics", () => {
    client.subscribe(topics.driveParams, vi.fn());
    client.connect();
    lastSocket().acceptConnection();

    expect(lastSocket().url).toBe(HUB_URL);
    expect(lastSocket().binaryType).toBe("arraybuffer");
    expect(lastSocket().sent.map((frame) => frame.body)).toMatchObject([
      { case: "hello", value: { role: Role.DASHBOARD, clientName: "test" } },
      { case: "subscribe", value: { topics: ["drive/params"] } },
      { case: "timeSync" },
    ]);
    expect(client.connectionState).toBe("connected");
  });

  it("subscribes on the open connection when a topic is first watched", () => {
    client.connect();
    lastSocket().acceptConnection();
    client.subscribe(topics.spatialPhonePose, vi.fn());
    client.subscribe(topics.spatialPhonePose, vi.fn());

    const subscribes = lastSocket().sent.filter((frame) => frame.body.case === "subscribe");
    expect(subscribes.map((frame) => frame.body.value)).toMatchObject([
      { topics: ["spatial/phone_pose"] },
    ]);
  });

  it("stops a stream only after the last listener leaves and ignores late pictures", () => {
    client.connect();
    const socket = lastSocket();
    socket.acceptConnection();
    const first = client.subscribe(topics.cameraFrame, vi.fn());
    const second = client.subscribe(topics.cameraFrame, vi.fn());
    first();
    expect(socket.sentBodies("subscribe")).toHaveLength(1);
    socket.receivePublish("camera/frame", 1n, new Uint8Array());
    expect(client.latest(topics.cameraFrame)).toBeDefined();
    second();
    expect(socket.lastSent("subscribe").removeStreams).toEqual(["camera/frame"]);
    socket.receivePublish("camera/frame", 2n, new Uint8Array());
    expect(client.latest(topics.cameraFrame)).toBeUndefined();
    client.subscribe(topics.cameraFrame, vi.fn());
    expect(socket.lastSent("subscribe").topics).toEqual(["camera/frame"]);
    socket.receivePublish("camera/frame", 3n, new Uint8Array());
    expect(client.latest(topics.cameraFrame)).toBeDefined();
  });

  it("decodes published frames into typed messages and notifies listeners", () => {
    const onChange = vi.fn();
    client.subscribe(topics.driveParams, onChange);
    client.connect();
    lastSocket().acceptConnection();

    lastSocket().receivePublish("drive/params", 1n, driveParams(0.8));

    expect(onChange).toHaveBeenCalledOnce();
    expect(client.latest(topics.driveParams)?.maxDuty).toBeCloseTo(0.8);
  });

  it("round-trips a publish through the wire Frame", () => {
    client.connect();
    lastSocket().acceptConnection();

    expect(client.publish(topics.driveParams, { maxDuty: 0.5, commandTimeoutMs: 300 })).toBe(true);
    expect(client.publish(topics.driveParams, { maxDuty: 0.6 })).toBe(true);

    const publishes: Publish[] = lastSocket().sentBodies("publish");
    expect(publishes.map((publish) => [publish.topic, publish.seq])).toEqual([
      ["drive/params", 1n],
      ["drive/params", 2n],
    ]);
    const first = publishes[0];
    expect(first && fromBinary(DriveParamsSchema, first.payload)).toMatchObject({
      maxDuty: 0.5,
      commandTimeoutMs: 300,
    });
  });

  it("retains its own state publishes but not stream publishes", () => {
    client.connect();
    lastSocket().acceptConnection();

    client.publish(topics.driveParams, { maxDuty: 0.5 });
    client.publish(topics.driveCommand, {
      target: { case: "twist", value: { linearMps: 0.2 } },
    });

    expect(client.latest(topics.driveParams)?.maxDuty).toBe(0.5);
    expect(client.latest(topics.driveCommand)).toBeUndefined();
  });

  it("does not send while disconnected", () => {
    client.connect();

    expect(client.publish(topics.driveParams, { maxDuty: 0.5 })).toBe(false);
    expect(lastSocket().sent).toEqual([]);
    expect(client.latest(topics.driveParams)).toBeUndefined();
  });

  it("drops frames whose seq is not newer than the last one", () => {
    const onChange = vi.fn();
    client.subscribe(topics.driveParams, onChange);
    client.connect();
    lastSocket().acceptConnection();

    lastSocket().receivePublish("drive/params", 5n, driveParams(0.5));
    lastSocket().receivePublish("drive/params", 4n, driveParams(0.4));
    lastSocket().receivePublish("drive/params", 5n, driveParams(0.45));

    expect(onChange).toHaveBeenCalledOnce();
    expect(client.latest(topics.driveParams)?.maxDuty).toBe(0.5);
  });

  it("keeps the last value across a reconnect and accepts the replay of a restarted hub", () => {
    client.subscribe(topics.driveParams, vi.fn());
    client.connect();
    lastSocket().acceptConnection();
    lastSocket().receivePublish("drive/params", 9n, driveParams(0.9));

    lastSocket().drop();
    expect(client.latest(topics.driveParams)?.maxDuty).toBeCloseTo(0.9);

    vi.advanceTimersByTime(100);
    lastSocket().acceptConnection();
    lastSocket().receivePublish("drive/params", 1n, driveParams(0.7));

    expect(client.latest(topics.driveParams)?.maxDuty).toBeCloseTo(0.7);
  });

  it("reconnects with exponential backoff and resubscribes", () => {
    client.subscribe(topics.spatialPhonePose, vi.fn());
    client.connect();
    expect(client.connectionState).toBe("connecting");

    lastSocket().drop();
    expect(client.connectionState).toBe("disconnected");
    vi.advanceTimersByTime(99);
    expect(sockets).toHaveLength(1);
    vi.advanceTimersByTime(1);
    expect(sockets).toHaveLength(2);
    expect(client.connectionState).toBe("disconnected");

    lastSocket().drop();
    vi.advanceTimersByTime(199);
    expect(sockets).toHaveLength(2);
    vi.advanceTimersByTime(1);
    expect(sockets).toHaveLength(3);

    lastSocket().drop();
    vi.advanceTimersByTime(400);
    lastSocket().drop();
    vi.advanceTimersByTime(400);
    expect(sockets).toHaveLength(5);

    lastSocket().acceptConnection();
    expect(client.connectionState).toBe("connected");
    expect(lastSocket().sent.map((frame) => frame.body.case)).toEqual([
      "hello",
      "subscribe",
      "timeSync",
    ]);

    lastSocket().drop();
    vi.advanceTimersByTime(100);
    expect(sockets).toHaveLength(6);
  });

  it("gives up on a hub that went silent without closing the socket, and reconnects", () => {
    client.connect();
    lastSocket().acceptConnection();
    const silent = lastSocket();

    // Anything arriving proves the hub is there.
    vi.advanceTimersByTime(TIME_SYNC_INTERVAL_MS * MAX_UNANSWERED_TIME_SYNCS - 1);
    silent.receivePublish("hub/presence", 1n, new Uint8Array());
    vi.advanceTimersByTime(TIME_SYNC_INTERVAL_MS * (MAX_UNANSWERED_TIME_SYNCS - 1));
    expect(client.connectionState).toBe("connected");

    vi.advanceTimersByTime(TIME_SYNC_INTERVAL_MS * MAX_UNANSWERED_TIME_SYNCS);
    expect(client.connectionState).toBe("disconnected");
    expect(silent.isClosed).toBe(true);

    vi.advanceTimersByTime(100);
    expect(sockets).toHaveLength(2);
  });

  it("presents its access token in every Hello", () => {
    client.setAccessToken("s3cret");
    client.connect();
    lastSocket().acceptConnection();
    lastSocket().drop();
    vi.advanceTimersByTime(100);
    lastSocket().acceptConnection();

    expect(sockets.map((socket) => socket.lastSent("hello").token)).toEqual(["s3cret", "s3cret"]);
  });

  it("waits for another token instead of retrying when the hub refuses this one", () => {
    client.connect();
    lastSocket().acceptConnection();
    lastSocket().drop(CloseCode.TOKEN_REJECTED);

    expect(client.connectionState).toBe("rejected");
    vi.advanceTimersByTime(10_000);
    expect(sockets).toHaveLength(1);

    client.setAccessToken("s3cret");
    expect(client.connectionState).toBe("connecting");
    expect(sockets).toHaveLength(2);
    lastSocket().acceptConnection();
    expect(lastSocket().lastSent("hello").token).toBe("s3cret");
    expect(client.connectionState).toBe("connected");
  });

  it("stops reconnecting once closed", () => {
    client.connect();
    lastSocket().acceptConnection();

    client.close();
    vi.advanceTimersByTime(10_000);

    expect(sockets).toHaveLength(1);
    expect(lastSocket().isClosed).toBe(true);
    expect(client.connectionState).toBe("disconnected");
  });

  describe("call", () => {
    function connected(): FakeSocket {
      client.connect();
      lastSocket().acceptConnection();
      return lastSocket();
    }

    function reply(socket: FakeSocket, call: Call, ok: boolean, error = ""): void {
      socket.receive({ body: { case: "reply", value: { callId: call.callId, ok, error } } });
    }

    it("sends a Call frame and resolves when the hub accepts it", async () => {
      const socket = connected();

      const result = client.call(topics.calibrationStart, { startAtUnixNs: 42n });
      const call = socket.lastSent("call");
      expect(call.topic).toBe("calibration/start");
      expect(fromBinary(StartCalibrationSchema, call.payload).startAtUnixNs).toBe(42n);

      reply(socket, call, true);
      await expect(result).resolves.toBeUndefined();
    });

    it("matches replies to calls by id", async () => {
      const socket = connected();

      const start = client.call(topics.calibrationStart, {});
      const startCall = socket.lastSent("call");
      const cancel = client.call(topics.calibrationCancel, {});
      const cancelCall = socket.lastSent("call");
      expect(cancelCall.callId).not.toBe(startCall.callId);

      reply(socket, cancelCall, false, "nothing to cancel");
      reply(socket, startCall, true);

      await expect(start).resolves.toBeUndefined();
      await expect(cancel).rejects.toThrow(new CallError("nothing to cancel"));
    });

    it("rejects with the hub's reason when the owner refuses", async () => {
      const socket = connected();

      const result = client.call(topics.calibrationStart, {});
      reply(socket, socket.lastSent("call"), false, "phone is not tracking");

      await expect(result).rejects.toThrow(new CallError("phone is not tracking"));
    });

    it("rejects when no reply arrives in time and ignores a late one", async () => {
      const socket = connected();

      const result = client.call(topics.calibrationStart, {});
      const assertion = expect(result).rejects.toBeInstanceOf(CallError);
      vi.advanceTimersByTime(CALL_TIMEOUT_MS);
      await assertion;

      expect(() => reply(socket, socket.lastSent("call"), true)).not.toThrow();
    });

    it("rejects pending calls when the connection drops", async () => {
      const socket = connected();

      const result = client.call(topics.calibrationCancel, {});
      socket.drop();

      await expect(result).rejects.toBeInstanceOf(CallError);
    });

    it("rejects without sending while disconnected", async () => {
      client.connect();

      await expect(client.call(topics.calibrationCancel, {})).rejects.toBeInstanceOf(CallError);
      expect(lastSocket().sent).toEqual([]);
    });

    it("keeps command topics and published topics apart at the type level", () => {
      connected();

      // @ts-expect-error command topics are called, not published
      expect(() => client.publish(topics.calibrationStart, {})).not.toThrow();
      // @ts-expect-error only command topics can be called
      void client.call(topics.driveParams, {}).catch(() => undefined);
    });
  });

  describe("hub clock", () => {
    function localNowMs(): number {
      return performance.timeOrigin + performance.now();
    }

    /** Answers the newest TimeSync as a hub whose clock runs `offsetMs` ahead, with the given one-way delays. */
    function answerTimeSync(socket: FakeSocket, offsetMs: number, upMs: number, downMs: number) {
      const request: TimeSync = socket.lastSent("timeSync");
      vi.advanceTimersByTime(upMs);
      const hubUnixNs = unixMsToNs(localNowMs() + offsetMs);
      vi.advanceTimersByTime(downMs);
      socket.receive({
        body: {
          case: "timeSync",
          value: { clientSentNs: request.clientSentNs, hubUnixNs },
        },
      });
    }

    it("is unknown until the first exchange completes", () => {
      client.connect();
      lastSocket().acceptConnection();

      expect(lastSocket().sentBodies("timeSync")).toHaveLength(1);
      expect(client.hubClock).toBeUndefined();
    });

    it("estimates the offset and repeats the exchange periodically", () => {
      const onChange = vi.fn();
      client.onHubClockChange(onChange);
      client.connect();
      lastSocket().acceptConnection();

      answerTimeSync(lastSocket(), 1_000, 4, 4);

      expect(onChange).toHaveBeenCalledOnce();
      expect(client.hubClock?.offsetMs).toBeCloseTo(1_000, 0);
      expect(client.hubClock?.now()).toBeCloseTo(localNowMs() + 1_000, 0);

      vi.advanceTimersByTime(TIME_SYNC_INTERVAL_MS);
      expect(lastSocket().sentBodies("timeSync")).toHaveLength(2);
    });

    it("reports its round trip to the hub once it has measured one", () => {
      client.connect();
      lastSocket().acceptConnection();
      expect(lastSocket().lastSent("timeSync").roundTripUs).toBe(0);

      answerTimeSync(lastSocket(), 0, 3, 5);
      vi.advanceTimersByTime(TIME_SYNC_INTERVAL_MS);

      expect(lastSocket().lastSent("timeSync").roundTripUs).toBeCloseTo(8_000, -2);
    });

    it("follows the sample with the shortest round trip", () => {
      client.connect();
      lastSocket().acceptConnection();

      answerTimeSync(lastSocket(), 1_000, 5, 5);
      vi.advanceTimersToNextTimer();
      // A slow, lopsided round trip shifts the midpoint estimate by 40 ms.
      answerTimeSync(lastSocket(), 1_000, 90, 10);
      expect(client.hubClock?.offsetMs).toBeCloseTo(1_000, 0);

      vi.advanceTimersToNextTimer();
      answerTimeSync(lastSocket(), 1_200, 1, 1);
      expect(client.hubClock?.offsetMs).toBeCloseTo(1_200, 0);
    });

    it("stamps publishes with hub time once known", () => {
      client.connect();
      lastSocket().acceptConnection();
      answerTimeSync(lastSocket(), 60_000, 2, 2);

      client.publish(topics.driveParams, { maxDuty: 0.5 });

      const sentAtMs = unixNsToMs(lastSocket().lastSent("publish").sentAtUnixNs);
      expect(sentAtMs).toBeCloseTo(localNowMs() + 60_000, 0);
    });

    it("stops exchanging while disconnected", () => {
      client.connect();
      lastSocket().acceptConnection();
      const socket = lastSocket();

      socket.drop();
      vi.advanceTimersByTime(TIME_SYNC_INTERVAL_MS * 3);

      expect(socket.sentBodies("timeSync")).toHaveLength(1);
    });
  });
});
