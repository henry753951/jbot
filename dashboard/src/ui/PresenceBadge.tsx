import { Button } from "@astryxdesign/core/Button";
import { HStack } from "@astryxdesign/core/HStack";
import { Popover } from "@astryxdesign/core/Popover";
import { StatusDot } from "@astryxdesign/core/StatusDot";
import { Text } from "@astryxdesign/core/Text";
import { VStack } from "@astryxdesign/core/VStack";

import type { Peer } from "../gen/proto/jbot/v1/hub_pb";
import { Role } from "../sync";
import { clientName, roleName, roundTripMs, usePresence } from "./presence";
import type { PresenceSummary } from "./presence";
import type { StatusTone } from "./StatusLabel";
import styles from "./PresenceBadge.module.css";

// The peers that decide whether the robot can move come first.
const ROLE_ORDER = [Role.ROBOT, Role.PHONE, Role.SERVICE, Role.DASHBOARD, Role.UNSPECIFIED];

const HUB_TONES = {
  connected: "success",
  connecting: "warning",
  disconnected: "error",
  rejected: "error",
} as const satisfies Record<PresenceSummary["hub"], StatusTone>;

function PeerRow({ peer }: { peer: Peer }) {
  const roundTrip = roundTripMs(peer);
  return (
    <HStack gap={2} align="center">
      <StatusDot variant="success" label="Online" />
      <Text type="label">{roleName(peer.role)}</Text>
      <span className={styles.name}>
        <Text type="supporting" color="secondary" maxLines={1}>
          {clientName(peer)}
        </Text>
      </span>
      <Text type="supporting" color="secondary" hasTabularNumbers>
        {roundTrip === undefined ? "—" : `${String(roundTrip)} ms`}
      </Text>
    </HStack>
  );
}

function MissingRow({ role }: { role: string }) {
  return (
    <HStack gap={2} align="center">
      <StatusDot variant="error" label="Offline" />
      <Text type="label">{role}</Text>
      <span className={styles.name}>
        <Text type="supporting" color="secondary">
          offline
        </Text>
      </span>
    </HStack>
  );
}

/**
 * Hub, robot and phone at a glance: three dots and the one state that matters
 * most, with everyone on the hub and their round trip behind a click.
 */
export function PresenceBadge() {
  const { hub, robot, phone, peers, label } = usePresence();
  const isConnected = hub === "connected";
  const dots: { name: string; tone: StatusTone }[] = [
    { name: "Hub", tone: HUB_TONES[hub] },
    { name: "Robot", tone: !isConnected ? "neutral" : robot === undefined ? "error" : "success" },
    { name: "Phone", tone: !isConnected ? "neutral" : phone === undefined ? "warning" : "success" },
  ];

  return (
    <Popover
      label="Connected clients"
      placement="below"
      alignment="end"
      width={300}
      content={
        <VStack gap={2}>
          <Text type="label">{isConnected ? "Connected to the hub" : label}</Text>
          {isConnected && (
            <VStack gap={1.5}>
              {robot === undefined && <MissingRow role="Robot" />}
              {phone === undefined && <MissingRow role="Phone" />}
              {peers
                .toSorted((a, b) => ROLE_ORDER.indexOf(a.role) - ROLE_ORDER.indexOf(b.role))
                .map((peer, index) => (
                  <PeerRow key={`${String(peer.role)}:${peer.name}:${String(index)}`} peer={peer} />
                ))}
            </VStack>
          )}
          <Text type="supporting" color="secondary">
            {isConnected
              ? "Round trip is each client's best time sync with the hub."
              : "The dashboard retries on its own. Until then the robot's watchdog keeps the motors stopped."}
          </Text>
        </VStack>
      }
    >
      <Button label={`${label}. Show connected clients`} variant="ghost" size="sm">
        <span className={styles.trigger} data-alarm={robot === undefined}>
          <span className={styles.dots} aria-hidden>
            {dots.map((dot) => (
              <StatusDot
                key={dot.name}
                variant={dot.tone}
                label={dot.name}
                isPulsing={dot.name === "Hub" && hub === "connecting"}
              />
            ))}
          </span>
          <span role="status" className={robot === undefined ? styles.alarm : styles.quiet}>
            {label}
          </span>
        </span>
      </Button>
    </Popover>
  );
}
