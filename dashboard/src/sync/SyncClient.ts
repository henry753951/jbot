import { create, fromBinary, toBinary } from "@bufbuild/protobuf";
import type { MessageInitShape, MessageShape } from "@bufbuild/protobuf";

import { CloseCode, FrameSchema, Role } from "../gen/proto/jbot/v1/sync_pb";
import type { Reply, TimeSync } from "../gen/proto/jbot/v1/sync_pb";
import type { Topic } from "../gen/topics";
import { HubClockEstimator, localNow, unixMsToNs, unixNsToMs } from "./hubClock";
import type { HubClock } from "./hubClock";
import type { CommandTopic, PublishTopic } from "./topicKinds";

/**
 * `rejected`: the hub refused the access token (or none was given) and the
 * client waits for `setAccessToken` instead of retrying.
 */
export type ConnectionState = "connecting" | "connected" | "disconnected" | "rejected";

/** The part of the browser `WebSocket` the client uses, so tests can supply a fake. */
export interface SyncSocket {
  binaryType: BinaryType;
  onopen: ((event: Event) => void) | null;
  onmessage: ((event: MessageEvent) => void) | null;
  onclose: ((event: CloseEvent) => void) | null;
  send(data: Uint8Array<ArrayBuffer>): void;
  close(): void;
}

export interface SyncClientOptions {
  /** Absolute `ws:` or `wss:` URL of the hub's sync endpoint. */
  url: string;
  clientName: string;
  /** The hub's access token, sent in Hello; empty for a hub that needs none. */
  accessToken?: string;
  createSocket?: (url: string) => SyncSocket;
  initialRetryDelayMs?: number;
  maxRetryDelayMs?: number;
}

/** A command the hub refused, did not answer in time, or could not be sent. */
export class CallError extends Error {
  override readonly name = "CallError";
}

interface TopicEntry {
  readonly topic: Topic;
  latest: unknown;
  lastReceivedSeq: bigint;
  lastPublishedSeq: bigint;
  isSubscribed: boolean;
  readonly listeners: Set<() => void>;
}

interface PendingCall {
  readonly resolve: () => void;
  readonly reject: (error: CallError) => void;
  readonly timer: ReturnType<typeof setTimeout>;
}

export const CALL_TIMEOUT_MS = 5_000;
export const TIME_SYNC_INTERVAL_MS = 2_000;
/**
 * TimeSync requests in a row that may go unanswered, with nothing else
 * arriving either, before the connection counts as dead. A hub that vanished
 * without closing the socket (Wi-Fi gone, laptop asleep) would otherwise
 * look connected until TCP gives up, minutes later.
 */
export const MAX_UNANSWERED_TIME_SYNCS = 3;
const MAX_CALL_ID = 0xffff_ffff;

/** The hub's sync endpoint on the origin that served the page. */
export function sameOriginSyncUrl(location: Location): string {
  const url = new URL("/sync", location.href);
  url.protocol = location.protocol === "https:" ? "wss:" : "ws:";
  return url.toString();
}

/**
 * Connection to the sync hub as the dashboard role. Keeps the newest message
 * of every subscribed topic, estimates the hub clock, and reconnects with
 * exponential backoff until `close()` is called.
 */
export class SyncClient {
  readonly #options: Required<Omit<SyncClientOptions, "accessToken">>;
  readonly #topics = new Map<string, TopicEntry>();
  readonly #connectionListeners = new Set<() => void>();
  readonly #clockListeners = new Set<() => void>();
  readonly #pendingCalls = new Map<number, PendingCall>();
  readonly #clock = new HubClockEstimator();
  #socket: SyncSocket | undefined;
  #state: ConnectionState = "disconnected";
  #retryDelayMs: number;
  #retryTimer: ReturnType<typeof setTimeout> | undefined;
  #timeSyncTimer: ReturnType<typeof setInterval> | undefined;
  #lastCallId = 0;
  #unansweredTimeSyncs = 0;
  #isClosed = true;
  #accessToken: string;

  constructor(options: SyncClientOptions) {
    this.#accessToken = options.accessToken ?? "";
    this.#options = {
      createSocket: (url) => new WebSocket(url),
      initialRetryDelayMs: 500,
      maxRetryDelayMs: 8_000,
      ...options,
    };
    this.#retryDelayMs = this.#options.initialRetryDelayMs;
  }

  get connectionState(): ConnectionState {
    return this.#state;
  }

  /**
   * The hub clock, or undefined until the first TimeSync exchange completes.
   * The estimate outlives reconnects: it relates two wall clocks, not a
   * connection.
   */
  get hubClock(): HubClock | undefined {
    return this.#clock.clock;
  }

  /** The token the client presents; empty when it has none. */
  get accessToken(): string {
    return this.#accessToken;
  }

  /** Presents `token` from now on, reconnecting at once if the hub refused the last one. */
  setAccessToken(token: string): void {
    this.#accessToken = token;
    if (this.#state !== "rejected") return;
    this.#retryDelayMs = this.#options.initialRetryDelayMs;
    this.#setState("connecting");
    this.#open();
  }

  connect(): void {
    if (!this.#isClosed) return;
    this.#isClosed = false;
    this.#setState("connecting");
    this.#open();
  }

  close(): void {
    this.#isClosed = true;
    clearTimeout(this.#retryTimer);
    this.#retryTimer = undefined;
    this.#socket?.close();
    this.#detachSocket();
    this.#setState("disconnected");
  }

  onConnectionStateChange(listener: () => void): () => void {
    this.#connectionListeners.add(listener);
    return () => this.#connectionListeners.delete(listener);
  }

  onHubClockChange(listener: () => void): () => void {
    this.#clockListeners.add(listener);
    return () => this.#clockListeners.delete(listener);
  }

  /** The newest message seen on `topic`, or undefined before the first one. */
  latest<T extends PublishTopic>(topic: T): MessageShape<T["schema"]> | undefined {
    return this.#topics.get(topic.name)?.latest as MessageShape<T["schema"]> | undefined;
  }

  /**
   * Calls `onChange` whenever `latest(topic)` changes. Only state subscriptions outlive listeners.
   */
  subscribe(topic: PublishTopic, onChange: () => void): () => void {
    const entry = this.#entry(topic);
    entry.listeners.add(onChange);
    if (!entry.isSubscribed) {
      entry.isSubscribed = true;
      if (this.#state === "connected") this.#sendSubscribe([topic.name]);
    }
    return () => {
      if (!entry.listeners.delete(onChange) || entry.listeners.size || topic.kind !== "stream")
        return;
      entry.isSubscribed = false;
      entry.latest = undefined;
      if (this.#state === "connected") {
        this.#send({ body: { case: "subscribe", value: { removeStreams: [topic.name] } } });
      }
    };
  }

  /**
   * Sends `value` on `topic`, stamped with the hub clock once it is known and
   * the local clock before that. Returns false without sending while
   * disconnected: streams are lossy by design, and on reconnect the hub
   * replays the retained value of every state topic.
   */
  publish<T extends PublishTopic>(topic: T, value: MessageInitShape<T["schema"]>): boolean {
    if (this.#state !== "connected") return false;
    const message = create(topic.schema, value);
    const entry = this.#entry(topic);
    entry.lastPublishedSeq += 1n;
    this.#send({
      body: {
        case: "publish",
        value: {
          topic: topic.name,
          seq: entry.lastPublishedSeq,
          sentAtUnixNs: unixMsToNs(this.hubClock?.now() ?? localNow()),
          payload: toBinary(topic.schema, message),
        },
      },
    });
    if (topic.kind === "state") this.#update(entry, message);
    return true;
  }

  /**
   * Sends `value` to the owner of a command topic. Resolves when the owner
   * accepts it; rejects with a `CallError` carrying the owner's reason, when
   * no reply arrives within `CALL_TIMEOUT_MS`, or when the connection is down
   * or drops first. A timed-out command may still have been carried out.
   */
  call<T extends CommandTopic>(topic: T, value: MessageInitShape<T["schema"]>): Promise<void> {
    if (this.#state !== "connected") {
      return Promise.reject(new CallError("Not connected to the hub"));
    }
    const callId = this.#nextCallId();
    const payload = toBinary(topic.schema, create(topic.schema, value));
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.#pendingCalls.delete(callId);
        reject(new CallError(`The hub did not answer ${topic.name} in time`));
      }, CALL_TIMEOUT_MS);
      this.#pendingCalls.set(callId, { resolve, reject, timer });
      this.#send({ body: { case: "call", value: { callId, topic: topic.name, payload } } });
    });
  }

  #nextCallId(): number {
    this.#lastCallId = (this.#lastCallId % MAX_CALL_ID) + 1;
    return this.#lastCallId;
  }

  #entry(topic: Topic): TopicEntry {
    let entry = this.#topics.get(topic.name);
    if (entry === undefined) {
      entry = {
        topic,
        latest: undefined,
        lastReceivedSeq: -1n,
        lastPublishedSeq: 0n,
        isSubscribed: false,
        listeners: new Set(),
      };
      this.#topics.set(topic.name, entry);
    }
    return entry;
  }

  /** Retries stay "disconnected" so the UI does not flicker while the hub is down. */
  #open(): void {
    const socket = this.#options.createSocket(this.#options.url);
    socket.binaryType = "arraybuffer";
    socket.onopen = () => this.#handleOpen();
    socket.onmessage = (event) => this.#handleMessage(event.data);
    socket.onclose = (event) => this.#handleClose(event.code);
    this.#socket = socket;
  }

  #handleOpen(): void {
    this.#retryDelayMs = this.#options.initialRetryDelayMs;
    // A new connection may be to a restarted hub whose sequence numbers began
    // again, so seq comparisons only hold within one connection.
    for (const entry of this.#topics.values()) entry.lastReceivedSeq = -1n;
    this.#send({
      body: {
        case: "hello",
        value: {
          role: Role.DASHBOARD,
          clientName: this.#options.clientName,
          token: this.#accessToken,
        },
      },
    });
    const subscribed = [...this.#topics.values()]
      .filter((entry) => entry.isSubscribed)
      .map((entry) => entry.topic.name);
    if (subscribed.length > 0) this.#sendSubscribe(subscribed);
    this.#unansweredTimeSyncs = 0;
    this.#sendTimeSync();
    this.#timeSyncTimer = setInterval(() => this.#tick(), TIME_SYNC_INTERVAL_MS);
    this.#setState("connected");
  }

  #handleMessage(data: unknown): void {
    if (!(data instanceof ArrayBuffer)) {
      throw new TypeError("Sync hub sent a text message; the protocol is binary Frames only");
    }
    this.#unansweredTimeSyncs = 0;
    const { body } = fromBinary(FrameSchema, new Uint8Array(data));
    switch (body.case) {
      case "publish": {
        const { topic, seq, payload } = body.value;
        const entry = this.#topics.get(topic);
        if (!entry?.isSubscribed || seq <= entry.lastReceivedSeq) return;
        entry.lastReceivedSeq = seq;
        this.#update(entry, fromBinary(entry.topic.schema, payload));
        return;
      }
      case "reply":
        this.#settleCall(body.value);
        return;
      case "timeSync":
        this.#addClockSample(body.value);
        return;
      default:
        // Welcome only matters to clients with a datagram channel; browsers have none.
        return;
    }
  }

  #settleCall({ callId, ok, error }: Reply): void {
    const pending = this.#pendingCalls.get(callId);
    if (pending === undefined) return;
    this.#pendingCalls.delete(callId);
    clearTimeout(pending.timer);
    if (ok) pending.resolve();
    else pending.reject(new CallError(error || "The hub refused the command"));
  }

  #addClockSample({ clientSentNs, hubUnixNs }: TimeSync): void {
    const changed = this.#clock.add(unixNsToMs(clientSentNs), unixNsToMs(hubUnixNs), localNow());
    if (!changed) return;
    for (const listener of this.#clockListeners) listener();
  }

  #tick(): void {
    if (this.#unansweredTimeSyncs >= MAX_UNANSWERED_TIME_SYNCS) {
      const socket = this.#socket;
      this.#handleClose();
      socket?.close();
      return;
    }
    this.#sendTimeSync();
  }

  #handleClose(code?: number): void {
    this.#detachSocket();
    if (code === CloseCode.TOKEN_REJECTED && !this.#isClosed) {
      this.#setState("rejected");
      return;
    }
    this.#setState("disconnected");
    if (this.#isClosed) return;
    this.#retryTimer = setTimeout(() => {
      this.#retryTimer = undefined;
      this.#open();
    }, this.#retryDelayMs);
    this.#retryDelayMs = Math.min(this.#retryDelayMs * 2, this.#options.maxRetryDelayMs);
  }

  #detachSocket(): void {
    clearInterval(this.#timeSyncTimer);
    this.#timeSyncTimer = undefined;
    for (const { reject, timer } of this.#pendingCalls.values()) {
      clearTimeout(timer);
      reject(new CallError("Lost the hub connection before it replied"));
    }
    this.#pendingCalls.clear();
    if (this.#socket === undefined) return;
    this.#socket.onopen = null;
    this.#socket.onmessage = null;
    this.#socket.onclose = null;
    this.#socket = undefined;
  }

  #sendSubscribe(topics: string[]): void {
    this.#send({ body: { case: "subscribe", value: { topics } } });
  }

  #sendTimeSync(): void {
    this.#unansweredTimeSyncs += 1;
    const roundTripMs = this.#clock.roundTripMs;
    this.#send({
      body: {
        case: "timeSync",
        value: {
          clientSentNs: unixMsToNs(localNow()),
          // Reported to the hub for hub/presence; zero until measured.
          roundTripUs: roundTripMs === undefined ? 0 : Math.max(1, Math.round(roundTripMs * 1000)),
        },
      },
    });
  }

  #send(frame: MessageInitShape<typeof FrameSchema>): void {
    this.#socket?.send(toBinary(FrameSchema, create(FrameSchema, frame)));
  }

  #update(entry: TopicEntry, message: unknown): void {
    entry.latest = message;
    for (const listener of entry.listeners) listener();
  }

  #setState(state: ConnectionState): void {
    if (this.#state === state) return;
    this.#state = state;
    for (const listener of this.#connectionListeners) listener();
  }
}
