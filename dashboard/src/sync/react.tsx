import {
  createContext,
  use,
  useCallback,
  useEffect,
  useEffectEvent,
  useRef,
  useSyncExternalStore,
} from "react";
import type { ReactNode } from "react";
import type { MessageInitShape, MessageShape } from "@bufbuild/protobuf";

import { storeAccessToken } from "./accessToken";
import type { HubClock } from "./hubClock";
import type { ConnectionState, SyncClient } from "./SyncClient";
import type { CommandTopic, PublishTopic } from "./topicKinds";

const SyncContext = createContext<SyncClient | null>(null);

export function SyncProvider({ client, children }: { client: SyncClient; children: ReactNode }) {
  return <SyncContext value={client}>{children}</SyncContext>;
}

function useSyncClient(): SyncClient {
  const client = use(SyncContext);
  if (client === null) throw new Error("Sync hooks must be used inside <SyncProvider>");
  return client;
}

/** Newest message on `topic`, or undefined until the first one arrives. */
export function useTopic<T extends PublishTopic>(topic: T): MessageShape<T["schema"]> | undefined {
  const client = useSyncClient();
  const subscribe = useCallback(
    (onChange: () => void) => client.subscribe(topic, onChange),
    [client, topic],
  );
  return useSyncExternalStore(subscribe, () => client.latest(topic));
}

/**
 * `select` applied to the newest message on `topic`, re-rendering only when
 * the selection changes by `isEqual`. Selects from undefined until the first
 * message. With `isSubscribed` false the hub is not asked for the topic, so a
 * high-rate stream costs nothing until needed; whatever already arrived is
 * still selected. Streams stop when the last listener leaves.
 */
export function useTopicSelector<T extends PublishTopic, Selected>(
  topic: T,
  select: (message: MessageShape<T["schema"]> | undefined) => Selected,
  { isEqual = Object.is, isSubscribed = true }: SelectorOptions<Selected> = {},
): Selected {
  const client = useSyncClient();
  const subscribe = useCallback(
    (onChange: () => void) => (isSubscribed ? client.subscribe(topic, onChange) : () => undefined),
    [client, topic, isSubscribed],
  );
  const cache = useRef<{ message: unknown; selected: Selected } | null>(null);
  const getSnapshot = () => {
    const message = client.latest(topic);
    const previous = cache.current;
    if (previous !== null && previous.message === message) return previous.selected;
    const selected = select(message);
    const stable =
      previous !== null && isEqual(previous.selected, selected) ? previous.selected : selected;
    cache.current = { message, selected: stable };
    return stable;
  };
  return useSyncExternalStore(subscribe, getSnapshot);
}

interface SelectorOptions<Selected> {
  isEqual?: (a: Selected, b: Selected) => boolean;
  isSubscribed?: boolean;
}

/**
 * Calls `listener` with every new message on `topic`, and once on mount with
 * the newest one if any (unless replayLatest is false), without rendering. For per-sample consumers such as
 * the 3D scene, which apply values imperatively. With `isSubscribed` false
 * nothing is delivered and the hub is not asked for the topic.
 */
export function useTopicListener<T extends PublishTopic>(
  topic: T,
  listener: (message: MessageShape<T["schema"]>) => void,
  {
    isSubscribed = true,
    replayLatest = true,
  }: { isSubscribed?: boolean; replayLatest?: boolean } = {},
): void {
  const client = useSyncClient();
  const onMessage = useEffectEvent(listener);
  useEffect(() => {
    if (!isSubscribed) return;
    const deliver = () => {
      const message = client.latest(topic);
      if (message !== undefined) onMessage(message);
    };
    if (replayLatest) deliver();
    return client.subscribe(topic, deliver);
  }, [client, topic, isSubscribed, replayLatest]);
}

/** Returns a stable function that publishes on `topic` and reports whether it was sent. */
export function usePublish<T extends PublishTopic>(
  topic: T,
): (value: MessageInitShape<T["schema"]>) => boolean {
  const client = useSyncClient();
  return useCallback((value) => client.publish(topic, value), [client, topic]);
}

/** Returns a stable function that calls the command `topic`; see `SyncClient.call`. */
export function useCall<T extends CommandTopic>(
  topic: T,
): (value: MessageInitShape<T["schema"]>) => Promise<void> {
  const client = useSyncClient();
  return useCallback((value) => client.call(topic, value), [client, topic]);
}

export function useConnectionState(): ConnectionState {
  const client = useSyncClient();
  const subscribe = useCallback(
    (onChange: () => void) => client.onConnectionStateChange(onChange),
    [client],
  );
  return useSyncExternalStore(subscribe, () => client.connectionState);
}

/** The hub clock, or undefined until it is known. Re-renders when the estimate changes. */
export function useHubClock(): HubClock | undefined {
  const client = useSyncClient();
  const subscribe = useCallback(
    (onChange: () => void) => client.onHubClockChange(onChange),
    [client],
  );
  return useSyncExternalStore(subscribe, () => client.hubClock);
}

/**
 * The access token the client presents, and a function that presents another
 * one (reconnecting if the hub refused the last) and stores it for the next
 * visit. Read the token while rendering for the "rejected" state only.
 */
export function useAccessToken(): { token: string; setToken: (token: string) => void } {
  const client = useSyncClient();
  const setToken = useCallback(
    (token: string) => {
      storeAccessToken(window.localStorage, token);
      client.setAccessToken(token);
    },
    [client],
  );
  return { token: client.accessToken, setToken };
}
