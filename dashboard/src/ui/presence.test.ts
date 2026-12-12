import { create } from "@bufbuild/protobuf";
import { describe, expect, it } from "vitest";

import { PeerSchema, PresenceSchema } from "../gen/proto/jbot/v1/hub_pb";
import { Role } from "../sync";
import { roundTripMs, summarisePresence } from "./presence";

function presence(...peers: [Role, string, number?][]) {
  return create(PresenceSchema, {
    peers: peers.map(([role, name, roundTripUs = 0]) => ({ role, name, roundTripUs })),
  });
}

const EVERYONE = presence(
  [Role.ROBOT, "jetbot"],
  [Role.DASHBOARD, "dashboard"],
  [Role.PHONE, "sim-phone"],
  [Role.SERVICE, "inference"],
  [Role.SERVICE, "planner"],
);

describe("summarisePresence", () => {
  it("names the robot, the phone and the services that could pilot", () => {
    const summary = summarisePresence("connected", EVERYONE);

    expect(summary.label).toBe("Robot online");
    expect(summary.robot?.name).toBe("jetbot");
    expect(summary.phone?.name).toBe("sim-phone");
    expect(summary.services.map((peer) => peer.name)).toEqual(["inference", "planner"]);
    expect(summary.peers).toHaveLength(5);
  });

  it("puts a missing robot first, since nothing drives without it", () => {
    const summary = summarisePresence("connected", presence([Role.DASHBOARD, "dashboard"]));

    expect(summary.label).toBe("Robot offline");
    expect(summary.robot).toBeUndefined();
  });

  it("reports a missing phone once the robot is there", () => {
    expect(summarisePresence("connected", presence([Role.ROBOT, "jetbot"])).label).toBe(
      "Phone offline",
    );
  });

  it("counts nobody online without a live hub connection, whatever presence it last saw", () => {
    for (const hub of ["disconnected", "connecting", "rejected"] as const) {
      const summary = summarisePresence(hub, EVERYONE);

      expect(summary.robot).toBeUndefined();
      expect(summary.phone).toBeUndefined();
      expect(summary.peers).toEqual([]);
    }
    expect(summarisePresence("disconnected", EVERYONE).label).toBe("Hub disconnected");
    expect(summarisePresence("connecting", EVERYONE).label).toBe("Connecting to hub");
    expect(summarisePresence("rejected", EVERYONE).label).toBe("Access token needed");
  });

  it("does not call the robot offline before the hub has said who is there", () => {
    expect(summarisePresence("connected", undefined).label).toBe("Hub connected");
  });
});

describe("roundTripMs", () => {
  it("rounds to whole milliseconds and is unknown until reported", () => {
    expect(roundTripMs(create(PeerSchema, { roundTripUs: 12_400 }))).toBe(12);
    expect(roundTripMs(create(PeerSchema, { roundTripUs: 300 }))).toBe(1);
    expect(roundTripMs(create(PeerSchema, { roundTripUs: 0 }))).toBeUndefined();
  });
});
