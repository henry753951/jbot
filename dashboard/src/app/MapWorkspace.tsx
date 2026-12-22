import { lazy, useState } from "react";
import { Button } from "@astryxdesign/core/Button";
import { Icon } from "@astryxdesign/core/Icon";
import { LayoutGrid, Presentation } from "lucide-react";
import { Selector } from "@astryxdesign/core/Selector";
import { EmptyState } from "@astryxdesign/core/EmptyState";
import { LibraryEditor } from "../features/library/LibraryEditor";
import { MapShelf } from "../features/library/MapShelf";
import { topics, useConnectionState, usePublish, useTopic } from "../sync";
import type { MapLabel } from "../gen/proto/jbot/v1/spatial_pb";
import { mapLibrary, revision, updateAnnotations } from "./mapLibrary";
import s from "./MapWorkspace.module.css";

const Demo = lazy(async () => ({
  default: (await import("../features/search/SearchPresentation")).SearchPresentation,
}));
const RoomSearch = lazy(async () => ({
  default: (await import("../features/search/RoomSearch")).RoomSearch,
}));
type View = "maps" | "search" | "demo";
const noLabels: MapLabel[] = [];
interface Props {
  view: View;
  scan?: string;
  navigate: (next: View, scan?: string) => void;
}

export default function MapWorkspace({ view, scan, navigate }: Props) {
  const library = useTopic(topics.spatialRoomLibrary);
  const active = useTopic(topics.spatialRoomMap);
  const annotations = useTopic(topics.spatialMapAnnotations);
  const publish = usePublish(topics.spatialMapAnnotations);
  const connected = useConnectionState() === "connected";
  const [dirty, setDirty] = useState(false);
  const rooms = annotations?.rooms ?? [];
  const { maps, current, room, saved, name, values } = mapLibrary(
    library?.maps,
    active,
    rooms,
    scan,
  );
  const labels = saved?.labels ?? noLabels;
  if (view === "maps" && !scan)
    return (
      <MapShelf
        incomplete={!!library && !!active?.id && !current}
        connected={connected}
        entries={maps.map((r) => ({
          room: r,
          key: revision(r),
          title: name(r),
          labels: values(r)?.labels ?? noLabels,
          current: r === current,
        }))}
        onEdit={(key) => navigate("maps", key)}
        onSearch={() => navigate("search")}
        onDemo={() => navigate("demo")}
      />
    );
  return (
    <div className={s.layout}>
      <div className={s.bar}>
        <Button
          size="sm"
          variant="ghost"
          label="地圖庫"
          tooltip="返回所有已儲存的房間"
          icon={<Icon icon={LayoutGrid} />}
          onClick={() => navigate("maps")}
        />
        {room && view !== "demo" && (
          <div className={s.picker}>
            <Selector
              label="已存地圖"
              isLabelHidden
              width="100%"
              options={maps.map((r) => ({
                value: revision(r),
                label: name(r),
                description:
                  (r === current ? "手機使用中 · " : "") +
                  new Date(Number(r.scannedAtUnixNs / 1000000n)).toLocaleString("zh-TW"),
              }))}
              value={revision(room)}
              onChange={(key) => navigate(view, key)}
            />
          </div>
        )}
        {room && view === "maps" && (
          <Button
            size="sm"
            variant="ghost"
            label="展示"
            tooltip={dirty ? "請先儲存變更" : "開啟搜尋展示"}
            icon={<Icon icon={Presentation} />}
            isDisabled={dirty}
            onClick={() => navigate("search", revision(room))}
          />
        )}
        {room && view === "search" && (
          <Button
            size="sm"
            variant="ghost"
            label="編輯"
            tooltip="編輯這張平面圖的區域與名稱"
            onClick={() => navigate("maps", revision(room))}
          />
        )}
      </div>
      {view === "demo" ? (
        <div className={s.demo}>
          <Demo />
        </div>
      ) : !room ? (
        <EmptyState
          title={connected ? "找不到這張地圖" : "等待 Hub 連線"}
          description="請回到地圖庫查看目前的掃描紀錄。"
        />
      ) : view === "maps" ? (
        <LibraryEditor
          key={revision(room)}
          room={room}
          labels={labels}
          title={saved?.title ?? ""}
          connected={connected}
          onSave={(labels, title) => publish(updateAnnotations(rooms, room, labels, title))}
          onDirtyChange={setDirty}
        />
      ) : (
        <RoomSearch
          key={revision(room)}
          room={room}
          title={name(room)}
          labels={labels}
          active={room === current}
        />
      )}
    </div>
  );
}
