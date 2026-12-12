import type { Peer, Presence } from "../gen/proto/jbot/v1/hub_pb";
import { Role, topics, useConnectionState, useTopic } from "../sync";
import type { ConnectionState, Sender } from "../sync";

export interface PresenceSummary {
  hub: ConnectionState;
  /** Undefined while the robot agent is not connected to the hub, or the hub is unreachable. */
  robot: Peer | undefined;
  phone: Peer | undefined;
  /** Backend workers that can pilot the robot, in the order they connected. */
  services: Peer[];
  /** Everyone on the hub, in the order they connected. */
  peers: Peer[];
  /** The one line that matters most right now: what stops driving, then what degrades it. */
  label: string;
}

/**
 * Who is on the hub, as far as the dashboard can tell. Presence the hub sent
 * before a disconnect is stale, so nobody counts as online without a live
 * connection.
 */
export function summarisePresence(
  hub: ConnectionState,
  presence: Presence | undefined,
): PresenceSummary {
  const peers = hub === "connected" ? (presence?.peers ?? []) : [];
  const robot = peers.find((peer) => peer.role === Role.ROBOT);
  const phone = peers.find((peer) => peer.role === Role.PHONE);
  const services = peers.filter((peer) => peer.role === Role.SERVICE);
  const base = { hub, robot, phone, services, peers };
  if (hub === "disconnected") return { ...base, label: "Hub disconnected" };
  if (hub === "rejected") return { ...base, label: "Access token needed" };
  if (hub === "connecting") return { ...base, label: "Connecting to hub" };
  if (presence === undefined) return { ...base, label: "Hub connected" };
  if (robot === undefined) return { ...base, label: "Robot offline" };
  if (phone === undefined) return { ...base, label: "Phone offline" };
  return { ...base, label: "Robot online" };
}

export function usePresence(): PresenceSummary {
  return summarisePresence(useConnectionState(), useTopic(topics.hubPresence));
}

const ROLE_NAMES: Record<Role, string> = {
  [Role.UNSPECIFIED]: "Unknown",
  [Role.ROBOT]: "Robot",
  [Role.PHONE]: "Phone",
  [Role.DASHBOARD]: "Dashboard",
  [Role.SERVICE]: "Service",
};

export function roleName(role: Role): string {
  return ROLE_NAMES[role];
}

/** A client as people call it: its name, or its role when it gave none. */
export function clientName({ role, name }: Pick<Sender, "role" | "name">): string {
  return name === "" ? roleName(role).toLowerCase() : name;
}

export function isSameClient(a: Pick<Sender, "role" | "name">, b: Pick<Sender, "role" | "name">) {
  return a.role === b.role && a.name === b.name;
}

/** Round trip in whole milliseconds, or undefined until the peer has reported one. */
export function roundTripMs(peer: Peer): number | undefined {
  return peer.roundTripUs === 0 ? undefined : Math.max(1, Math.round(peer.roundTripUs / 1000));
}
