import { Bot, Map, ArrowLeft, RefreshCw, PanelsTopLeft } from "lucide-react";
import { Button } from "@astryxdesign/core/Button";
import { Icon } from "@astryxdesign/core/Icon";
import { Component, lazy, Suspense, useEffect, useId, useState } from "react";
import type { ReactNode } from "react";
import { EmptyState } from "@astryxdesign/core/EmptyState";
import { AppShell } from "@astryxdesign/core/AppShell";
import { Heading } from "@astryxdesign/core/Heading";
import { RobotActivity } from "./RobotActivity";
import { Theme } from "@astryxdesign/core/theme";
import { TopNav } from "@astryxdesign/core/TopNav";

import { themes, defaultThemeSlug } from "../astryx-themes";
import { MapView } from "../features/map/MapView";
import { Panel } from "../ui/Panel";
import { Badge } from "@astryxdesign/core/Badge";
import { useConnectionState, useTopic, topics } from "../sync";
import { AccessTokenPrompt } from "../ui/AccessTokenPrompt";
import { ModeControl } from "../ui/ModeControl";
import { PresenceBadge } from "../ui/PresenceBadge";
import { StopButton } from "../ui/StopButton";
import { ControlTabList, ControlTabPanel } from "./ControlTabs";
import type { ControlTab } from "./ControlTabs";
import styles from "./App.module.css";

function ReloadButton() {
  return (
    <Button
      size="sm"
      label="重新載入"
      icon={<Icon icon={RefreshCw} />}
      tooltip="重新載入 Dashboard 以取得最新版本"
      onClick={() => window.location.reload()}
    />
  );
}

const SemanticPlan = lazy(async () => ({
  default: (await import("../scene/SemanticPlan")).SemanticPlan,
}));

function RoomFallback() {
  const room = useTopic(topics.spatialRoomMap);
  const annotations = useTopic(topics.spatialMapAnnotations);
  const saved = annotations?.rooms.find(
    (r) => r.roomId === room?.id && r.scannedAtUnixNs === room.scannedAtUnixNs,
  );
  const preview = room?.id && (room.surfaces.length || room.objects.length || room.sections.length);
  const title = [saved?.title, room?.name].find(Boolean) ?? "Room view";
  const unavailable = (
    <Panel title={title}>
      <div className={styles.roomFallback}>
        <EmptyState
          icon={<Icon icon={Map} />}
          title="無法載入房間視圖"
          description="請重新載入，或切換到其他分頁。"
          actions={<ReloadButton />}
        />
      </div>
    </Panel>
  );
  if (!room || !preview) return unavailable;
  return (
    <PanelBoundary name="平面圖" fallback={unavailable}>
      <Suspense fallback={unavailable}>
        <Panel title={title} status={<Badge label="靜態平面圖" />}>
          <div className={styles.roomFallback}>
            <div className={styles.plan}>
              <SemanticPlan room={room} labels={saved?.labels ?? []} />
            </div>
            <div className={styles.recover}>
              <span>即時視圖載入失敗</span>
              <ReloadButton />
            </div>
          </div>
        </Panel>
      </Suspense>
    </PanelBoundary>
  );
}

// A failed lazy import (e.g. after a deployment) must leave the stop button available.
class PanelBoundary extends Component<
  { name: string; fallback?: ReactNode; children: ReactNode },
  { failed: boolean }
> {
  override state = { failed: false };
  static getDerivedStateFromError() {
    return { failed: true };
  }
  override render() {
    if (this.state.failed)
      return (
        this.props.fallback ?? (
          <div className={styles.failedPanel}>
            <EmptyState
              icon={<Icon icon={PanelsTopLeft} />}
              title={this.props.name + " 載入失敗"}
              description={
                this.props.name === "地圖庫"
                  ? "請重新載入以開啟地圖庫。"
                  : "可切換其他分頁，或重新載入再試一次。"
              }
              actions={<ReloadButton />}
            />
          </div>
        )
      );
    return this.props.children;
  }
}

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
        <PanelBoundary name="Room view" fallback={<RoomFallback />}>
          <MapView />
        </PanelBoundary>
      </div>
      <section className={styles.controls} aria-label="Controls">
        <div className={styles.tabs}>
          <div className={styles.state}>
            <Heading level={2}>Robot state</Heading>
            <RobotActivity />
          </div>
          <div className={styles.strip}>
            <ControlTabList selected={tab} onSelect={setTab} panelId={panelId} />
          </div>
        </div>
        <div className={styles.panel}>
          <PanelBoundary
            key={tab}
            name={
              tab === "calibration" ? "Calibrate" : tab === "parameters" ? "Parameters" : "Drive"
            }
          >
            <ControlTabPanel selected={tab} id={panelId} />
          </PanelBoundary>
        </div>
      </section>
    </div>
  );
}

const MapWorkspace = lazy(() => import("./MapWorkspace"));

function mapView(): "maps" | "search" | "demo" | undefined {
  const mode = new URLSearchParams(window.location.search).get("presentation");
  return mode === "maps" || mode === "search" || mode === "demo" ? mode : undefined;
}

export function App() {
  const [view, setView] = useState(mapView);
  const [scan, setScan] = useState(() => new URLSearchParams(window.location.search).get("scan"));
  const presenting = !!view;
  useEffect(() => {
    const sync = () => {
      setView(mapView());
      setScan(new URLSearchParams(window.location.search).get("scan"));
    };
    window.addEventListener("popstate", sync);
    return () => window.removeEventListener("popstate", sync);
  }, []);
  function navigate(next: ReturnType<typeof mapView>, scan?: string) {
    const url = new URL(window.location.href);
    if (next) url.searchParams.set("presentation", next);
    else url.searchParams.delete("presentation");
    if (scan) url.searchParams.set("scan", scan);
    else url.searchParams.delete("scan");
    setScan(scan ?? null);
    window.history.pushState(null, "", url);
    setView(next);
  }
  const isRejected = useConnectionState() === "rejected";
  return (
    <Theme
      theme={themes[defaultThemeSlug]}
      mode={view === "demo" || view === "search" ? "dark" : "system"}
    >
      <AppShell
        topNav={
          <TopNav
            heading={
              <div className={styles.navStart}>
                <div className={styles.brand}>
                  <Icon icon={Bot} />
                  <Heading level={3}>JBot</Heading>
                </div>
                {!presenting && <ModeControl />}
                <Button
                  label={presenting ? "返回 Dashboard" : "地圖庫"}
                  size="sm"
                  variant="ghost"
                  icon={<Icon icon={presenting ? ArrowLeft : Map} />}
                  onClick={() => navigate(view ? undefined : "maps")}
                  tooltip={presenting ? "返回操作畫面" : "地圖編輯與搜尋展示"}
                >
                  <span className={styles.shortLabel}>{presenting ? "返回" : "地圖"}</span>
                  <span className={styles.switchLabel}>
                    {presenting ? "返回 Dashboard" : "地圖庫"}
                  </span>
                </Button>
              </div>
            }
            endContent={
              <div className={styles.navEnd}>
                <PresenceBadge />
                <StopButton />
              </div>
            }
          />
        }
      >
        {isRejected && view !== "demo" ? (
          <AccessTokenPrompt />
        ) : view ? (
          <PanelBoundary name="地圖庫">
            <Suspense fallback="載入地圖中…">
              <MapWorkspace scan={scan ?? undefined} view={view} navigate={navigate} />
            </Suspense>
          </PanelBoundary>
        ) : (
          <Workspace />
        )}
      </AppShell>
    </Theme>
  );
}
