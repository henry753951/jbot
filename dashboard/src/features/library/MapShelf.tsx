import { useEffect, useRef, useState } from "react";
import { Card } from "@astryxdesign/core/Card";
import { Badge } from "@astryxdesign/core/Badge";
import { Heading } from "@astryxdesign/core/Heading";
import { Text } from "@astryxdesign/core/Text";
import { Button } from "@astryxdesign/core/Button";
import { TextInput } from "@astryxdesign/core/TextInput";
import { EmptyState } from "@astryxdesign/core/EmptyState";
import { Icon } from "@astryxdesign/core/Icon";
import { ArrowUpRight, Presentation } from "lucide-react";
import type { MapLabel, RoomMap } from "../../gen/proto/jbot/v1/spatial_pb";
import { SemanticPlan } from "../../scene/SemanticPlan";
import s from "./MapShelf.module.css";

interface Entry {
  room: RoomMap;
  title: string;
  labels: readonly MapLabel[];
  current: boolean;
  key: string;
}
interface Props {
  entries: Entry[];
  connected: boolean;
  incomplete: boolean;
  onEdit: (key: string) => void;
  onSearch: () => void;
  onDemo: () => void;
}

function Preview({ room, labels }: Pick<Entry, "room" | "labels">) {
  const ref = useRef<HTMLDivElement>(null);
  const [visible, setVisible] = useState(false);
  useEffect(() => {
    const observer = new IntersectionObserver(([item]) => setVisible(!!item?.isIntersecting), {
      rootMargin: "200px",
    });
    if (ref.current) observer.observe(ref.current);
    return () => observer.disconnect();
  }, []);
  return (
    <div className={s.preview} ref={ref} aria-hidden="true">
      {visible && <SemanticPlan room={room} labels={labels} />}
    </div>
  );
}

export function MapShelf({ entries, connected, incomplete, onEdit, onSearch, onDemo }: Props) {
  const [query, setQuery] = useState("");
  const term = query.trim().toLowerCase();
  const shown = entries
    .filter(
      (e) =>
        !term ||
        [e.title, e.room.name, ...e.labels.map((l) => l.text)].some((t) =>
          t.toLowerCase().includes(term),
        ),
    )
    .sort((a, b) => Number(b.room.scannedAtUnixNs - a.room.scannedAtUnixNs));
  return (
    <section className={s.shelf}>
      <div className={s.content}>
        <header>
          <div>
            <Heading level={1}>地圖庫</Heading>
            <Text display="block" color="secondary">
              從 iPhone 掃描並儲存房間，在這裡框選區域、整理物件名稱。
            </Text>
          </div>
          <div className={s.actions}>
            <Button
              label="示範資料"
              tooltip="用模擬資料體驗搜尋流程"
              variant="ghost"
              onClick={onDemo}
            />
            {!!entries.length && (
              <Button
                label="搜尋展示"
                tooltip="查看地圖與近期觀測"
                icon={<Icon icon={Presentation} />}
                onClick={onSearch}
              />
            )}
          </div>
        </header>
        {incomplete && (
          <div role="status">
            <Text>使用中的房間尚未出現在地圖庫。請確認手機已完成儲存與同步。</Text>
          </div>
        )}
        {entries.length > 0 && (
          <div className={s.tools}>
            <Heading level={2}>已儲存的房間 · {entries.length}</Heading>
            <div className={s.filter}>
              <TextInput
                label="篩選地圖"
                isLabelHidden
                hasClear
                width="100%"
                placeholder="搜尋房間或自訂名稱"
                value={query}
                onChange={setQuery}
              />
            </div>
          </div>
        )}
        {!entries.length ? (
          <EmptyState
            title={connected ? "尚無已儲存的房間" : "等待 Hub 連線"}
            description="手機和 Dashboard 連上同一個 Hub 後，新房間會自動出現在這裡。"
          />
        ) : !shown.length ? (
          <EmptyState title="沒有相符的地圖" description="請試試其他名稱。" />
        ) : (
          <div className={s.grid}>
            {shown.map((e) => (
              <article key={e.key} className={s.tile}>
                <Card padding={0}>
                  <Preview room={e.room} labels={e.labels} />
                  <div className={s.info}>
                    <div className={s.line}>
                      <Heading level={3} maxLines={1}>
                        {e.title}
                      </Heading>
                      {e.current && <Badge label="使用中" />}
                    </div>
                    <Text color="secondary" type="supporting">
                      {new Date(Number(e.room.scannedAtUnixNs / 1000000n)).toLocaleDateString(
                        "zh-TW",
                      )}{" "}
                      掃描 · {e.room.objects.length} 件物件 ·{" "}
                      {e.labels.filter((l) => l.widthM > 0 && l.depthM > 0).length} 個框選區域
                    </Text>
                    <span className={s.open}>
                      <Icon icon={ArrowUpRight} />
                      <Text type="label">編輯平面圖</Text>
                    </span>
                  </div>
                </Card>
                <button
                  type="button"
                  className={s.cover}
                  aria-label={"編輯 " + e.title}
                  onClick={() => onEdit(e.key)}
                />
              </article>
            ))}
          </div>
        )}
      </div>
    </section>
  );
}
