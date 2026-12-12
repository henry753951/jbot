import { useId, useState } from "react";
import { AppShell } from "@astryxdesign/core/AppShell";
import { HStack } from "@astryxdesign/core/HStack";
import { Theme } from "@astryxdesign/core/theme";
import { TopNav, TopNavHeading } from "@astryxdesign/core/TopNav";

import { themes, defaultThemeSlug } from "../astryx-themes";
import { MapView } from "../features/map/MapView";
import { useConnectionState } from "../sync";
import { AccessTokenPrompt } from "../ui/AccessTokenPrompt";
import { ModeControl } from "../ui/ModeControl";
import { PresenceBadge } from "../ui/PresenceBadge";
import { StopButton } from "../ui/StopButton";
import { ControlTabList, ControlTabPanel } from "./ControlTabs";
import type { ControlTab } from "./ControlTabs";
import styles from "./App.module.css";

/**
 * One tree at every width, laid out by CSS: above 768px the room view fills
 * the page beside a 400px controls column whose tab strip stays pinned while
 * the panel scrolls; at 768px and below the page scrolls as one column with
 * the tab strip sticking to the top. Keeping the tree the same means crossing
 * the breakpoint never remounts the 3D view.
 */
function Workspace() {
  const [tab, setTab] = useState<ControlTab>("drive");
  const panelId = useId();
  return (
    <div className={styles.workspace}>
      <div className={styles.room}>
        <MapView />
      </div>
      <section className={styles.controls} aria-label="Controls">
        <div className={styles.tabs}>
          <ControlTabList selected={tab} onSelect={setTab} panelId={panelId} />
        </div>
        <div className={styles.panel}>
          <ControlTabPanel selected={tab} id={panelId} />
        </div>
      </section>
    </div>
  );
}

export function App() {
  const isRejected = useConnectionState() === "rejected";
  return (
    <Theme theme={themes[defaultThemeSlug]}>
      <AppShell
        topNav={
          <TopNav
            heading={
              <HStack gap={2} align="center">
                <span className={styles.brand}>
                  <TopNavHeading heading="JBot" />
                </span>
                <ModeControl />
              </HStack>
            }
            endContent={
              <HStack gap={2} align="center">
                <PresenceBadge />
                <StopButton />
              </HStack>
            }
          />
        }
      >
        {isRejected ? <AccessTokenPrompt /> : <Workspace />}
      </AppShell>
    </Theme>
  );
}
