import { Button } from "@astryxdesign/core/Button";
import { HStack } from "@astryxdesign/core/HStack";
import { Popover } from "@astryxdesign/core/Popover";
import { Text } from "@astryxdesign/core/Text";
import { VStack } from "@astryxdesign/core/VStack";

import type { Peer } from "../gen/proto/jbot/v1/hub_pb";
import { Role } from "../sync";
import { clientName, roleName, roundTripMs, usePresence } from "./presence";

import { Icon } from "@astryxdesign/core/Icon";
import {
  ChevronDown,
  Wifi,
  WifiOff,
  LoaderCircle,
  Smartphone,
  BotOff,
  Bot,
  Monitor,
  Server,
  KeyRound,
} from "lucide-react";
import styles from "./PresenceBadge.module.css";

// The peers that decide whether the robot can move come first.
const ROLE_ORDER = [Role.ROBOT, Role.PHONE, Role.SERVICE, Role.DASHBOARD, Role.UNSPECIFIED];

function PeerRow({ peer }: { peer: Peer }) {
  const roundTrip = roundTripMs(peer);
  return (
    <HStack gap={2} align="center">
      <Icon
        size="sm"
        icon={
          peer.role === Role.ROBOT
            ? Bot
            : peer.role === Role.PHONE
              ? Smartphone
              : peer.role === Role.DASHBOARD
                ? Monitor
                : Server
        }
      />
      <Text type="label">{roleName(peer.role)}</Text>
      <span className={styles.name}>
        <Text type="supporting" color="secondary" maxLines={1}>
          {clientName(peer).toLowerCase() === roleName(peer.role).toLowerCase()
            ? "Online"
            : clientName(peer)}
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
      <Icon size="sm" icon={role === "Robot" ? BotOff : Smartphone} />
      <Text type="label">{role}</Text>
      <span className={styles.name}>
        <Text type="supporting" color="secondary">
          Offline
        </Text>
      </span>
    </HStack>
  );
}

export function PresenceBadge() {
  const { hub, robot, phone, peers, label } = usePresence();
  const isConnected = hub === "connected";
  const symbol =
    hub === "rejected"
      ? KeyRound
      : hub === "connecting"
        ? LoaderCircle
        : !isConnected
          ? WifiOff
          : !robot && peers.length > 0
            ? BotOff
            : robot && !phone
              ? Smartphone
              : Wifi;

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
            {hub === "rejected"
              ? "Enter your access token to connect."
              : isConnected
                ? "Times show the best round trip to the hub."
                : "Reconnecting automatically. Drive controls are unavailable."}
          </Text>
        </VStack>
      }
    >
      <Button
        label={`${label}. Show connected clients`}
        variant="secondary"
        size="md"
        tooltip={label + " · 查看連線裝置與延遲"}
      >
        <span className={styles.trigger} role="status">
          <span className={styles.summary} key={label}>
            <Icon icon={symbol} size="sm" />
            <span className={styles.label}>{label}</span>
          </span>
          <Icon icon={ChevronDown} size="sm" />
        </span>
      </Button>
    </Popover>
  );
}
