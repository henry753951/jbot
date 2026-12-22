import { useEffect, useState } from "react";
import { create } from "@bufbuild/protobuf";
import { Button } from "@astryxdesign/core/Button";
import { HStack } from "@astryxdesign/core/HStack";
import { Icon } from "@astryxdesign/core/Icon";
import { IconButton } from "@astryxdesign/core/IconButton";
import { SegmentedControl, SegmentedControlItem } from "@astryxdesign/core/SegmentedControl";
import { Selector } from "@astryxdesign/core/Selector";
import { Text } from "@astryxdesign/core/Text";
import { Tooltip } from "@astryxdesign/core/Tooltip";
import { TextInput } from "@astryxdesign/core/TextInput";
import { VStack } from "@astryxdesign/core/VStack";
import { MousePointer2, Redo2, SquareDashed, Trash2, Undo2 } from "lucide-react";
import { MapLabelSchema, type MapLabel, type RoomMap } from "../../gen/proto/jbot/v1/spatial_pb";
import { SemanticPlan } from "../../scene/SemanticPlan";
import { planItems } from "../../scene/planGeometry";
import { NumericField } from "../../ui/NumericField";
import {
  area,
  editLabel,
  record,
  sameValues,
  step,
  type Draft,
  type AnnotationValues,
} from "./edits";
import s from "./LibraryEditor.module.css";

interface Props extends AnnotationValues {
  room: RoomMap;
  onSave: (labels: MapLabel[], title: string) => boolean;
  onDirtyChange?: (dirty: boolean) => void;
  connected: boolean;
}

// Keep unfinished edits across map switches without persisting layouts to disk.
const drafts = new Map<string, Draft>();
function warnBeforeUnload(event: BeforeUnloadEvent) {
  event.preventDefault();
}

export function LibraryEditor({ room, labels, title, onSave, onDirtyChange, connected }: Props) {
  const scan = room.id + ":" + String(room.scannedAtUnixNs);
  const saved = { labels, title };
  const [draft, setDraft] = useState(() => drafts.get(scan));
  const [selected, setSelected] = useState<string>();
  const [drawing, setDrawing] = useState(false);
  const [sending, setSending] = useState(false);
  const [error, setError] = useState("");
  const values = draft?.values ?? saved;
  const dirty = !!draft && !sameValues(values, draft.base);
  const conflict = draft && !sameValues(draft.base, saved);
  if (conflict && (!dirty || sameValues(values, saved))) {
    setDraft(undefined);
    setSending(false);
    setError("");
  }
  useEffect(() => {
    onDirtyChange?.(dirty);
  }, [dirty, onDirtyChange]);
  useEffect(() => {
    if (draft && dirty) drafts.set(scan, draft);
    else drafts.delete(scan);
    if (drafts.size) window.addEventListener("beforeunload", warnBeforeUnload);
    else window.removeEventListener("beforeunload", warnBeforeUnload);
  }, [draft, dirty, scan]);
  useEffect(() => {
    if (!sending) return;
    const timer = setTimeout(() => {
      setSending(false);
      setError("變更未套用，請重試。");
    }, 5000);
    return () => {
      clearTimeout(timer);
    };
  }, [sending]);

  const items = planItems(room, values.labels);
  const item = items.find((i) => i.key === selected);
  const label = values.labels.find((l) => l.key === selected);
  const zone = item?.kind === "zone" ? label : undefined;
  const invalid = values.labels.find((l) => !l.text.trim());

  function change(edit: Partial<AnnotationValues>, typing?: string) {
    if (sending) return;
    setError("");
    setDraft(record(draft, saved, { ...values, ...edit }, typing));
  }
  function select(key?: string) {
    setSelected(key);
    setDrawing(false);
  }
  function history(direction: "undo" | "redo") {
    if (!draft || sending) return;
    setDraft(step(draft, direction));
    setDrawing(false);
    setError("");
  }
  useEffect(() => {
    function escape(event: KeyboardEvent) {
      if (event.key === "Escape" && !event.isComposing && !event.defaultPrevented) select();
    }
    window.addEventListener("keydown", escape);
    return () => {
      window.removeEventListener("keydown", escape);
    };
  }, []);
  function draw(x: number, z: number, widthM: number, depthM: number) {
    const next = area(x, z, widthM, depthM);
    change({ labels: [...values.labels, next] });
    select(next.key);
  }
  function update(key: string, x: number, z: number, widthM: number, depthM: number) {
    const current = values.labels.find((l) => l.key === key);
    if (!current?.widthM || !current.depthM) return;
    change({ labels: editLabel(values.labels, key, area(x, z, widthM, depthM, current)) });
    select(key);
  }
  function save() {
    const next = values.title.trim();
    const cleaned = {
      title: next === room.name ? "" : next,
      labels: values.labels.map((l) => ({ ...l, text: l.text.trim() })),
    };
    if (sameValues(cleaned, saved)) {
      setDraft(undefined);
      return;
    }
    if (!onSave(cleaned.labels, cleaned.title)) {
      setError("無法送出，草稿已保留。");
      return;
    }
    change(cleaned);
    setSending(true);
    setDrawing(false);
  }
  function discard() {
    if (!window.confirm("捨棄這張地圖的所有未儲存變更？")) return;
    setDraft(undefined);
    setError("");
    select();
  }
  const status = conflict
    ? "其他裝置已更新地圖。請先複製需要的變更，再捨棄草稿以載入新版。"
    : error ||
      (!connected
        ? "Hub 未連線"
        : sending
          ? "正在送出…"
          : invalid
            ? "請補上空白的名稱。"
            : dirty
              ? "有未儲存的變更"
              : "沒有待儲存的變更");

  return (
    <div
      className={s.editor}
      onBlur={(event) => {
        if (draft?.typing && event.target instanceof HTMLInputElement)
          setDraft((current) => current && { ...current, typing: undefined });
      }}
      onKeyDown={(event) => {
        if (
          event.target instanceof HTMLInputElement ||
          event.nativeEvent.isComposing ||
          !(event.ctrlKey || event.metaKey) ||
          event.key.toLowerCase() !== "z"
        )
          return;
        event.preventDefault();
        history(event.shiftKey ? "redo" : "undo");
      }}
    >
      <div className={s.workspace}>
        <HStack gap={1} align="center" padding={1} className={s.toolbar}>
          <Tooltip content="選取可修改名稱或拖曳區域，框選可畫出新區域" touchTrigger="none">
            <SegmentedControl
              label="編輯工具"
              size="sm"
              value={drawing ? "draw" : "select"}
              onChange={(value) => {
                setDrawing(value === "draw");
                if (value === "draw") setSelected(undefined);
              }}
              isDisabled={sending}
            >
              <SegmentedControlItem
                value="select"
                label="選取"
                icon={<Icon icon={MousePointer2} />}
              />
              <SegmentedControlItem
                value="draw"
                label="框選區域"
                icon={<Icon icon={SquareDashed} />}
              />
            </SegmentedControl>
          </Tooltip>
          <span className={s.divider} />
          <IconButton
            label="復原"
            tooltip="復原上一步（⌘ / Ctrl + Z）"
            icon={<Icon icon={Undo2} />}
            size="sm"
            variant="ghost"
            isDisabled={sending || !draft?.past.length}
            onClick={() => history("undo")}
          />
          <IconButton
            label="重做"
            tooltip="重做（⌘ / Ctrl + Shift + Z）"
            icon={<Icon icon={Redo2} />}
            size="sm"
            variant="ghost"
            isDisabled={sending || !draft?.future.length}
            onClick={() => history("redo")}
          />
        </HStack>
        <div className={s.plan}>
          <SemanticPlan
            room={room}
            labels={values.labels}
            selected={selected}
            onSelect={select}
            onClear={() => select()}
            onDrawZone={drawing && !sending ? draw : undefined}
            onUpdateZone={drawing || sending ? undefined : update}
          />
        </div>
        <div role="status" className={s.hint}>
          <Text type="supporting" color="secondary">
            {drawing
              ? "在地圖上拖曳框選範圍，按 Esc 取消"
              : zone?.widthM
                ? "拖曳區域移動，拖曳角點調整大小"
                : "選取物件以重新命名，或框選自訂區域"}
          </Text>
        </div>
      </div>
      <div className={s.inspector}>
        <VStack gap={4}>
          <TextInput
            label="地圖名稱"
            placeholder={room.name || "未命名地圖"}
            value={values.title}
            onChange={(title) => change({ title }, "title")}
            isDisabled={sending}
            width="100%"
          />
          <Selector
            label="編輯項目"
            options={items.map((i) => ({
              value: i.key,
              label: i.text || "尚未命名",
              description: i.defaultText + " · " + i.x.toFixed(1) + " / " + i.z.toFixed(1) + " m",
            }))}
            value={item?.key ?? null}
            placeholder="從圖上選取或搜尋"
            hasClear
            hasSearch
            searchPlaceholder="搜尋名稱"
            emptySearchText="找不到項目"
            emptyText="請先框選區域"
            onChange={(key) => select(key ?? undefined)}
            width="100%"
          />
          {item ? (
            <VStack gap={3} key={item.key}>
              <TextInput
                label={item.defaultText + "名稱"}
                value={item.text}
                hasAutoFocus={!!zone && !item.text}
                placeholder={zone ? "例如：閱讀區" : item.defaultText}
                onChange={(text) =>
                  change(
                    {
                      labels: editLabel(
                        values.labels,
                        item.key,
                        text === item.defaultText && !zone
                          ? undefined
                          : { ...(label ?? create(MapLabelSchema, { key: item.key })), text },
                      ),
                    },
                    item.key,
                  )
                }
                isDisabled={sending}
                width="100%"
              />
              {zone && zone.widthM > 0 && zone.depthM > 0 && (
                <div className={s.dimensions}>
                  {(["widthM", "depthM"] as const).map((field) => (
                    <NumericField
                      key={field}
                      label={field === "widthM" ? "寬度" : "深度"}
                      units="m"
                      min={0.1}
                      step={0.1}
                      fractionDigits={2}
                      disabledMessage={sending ? "正在送出…" : undefined}
                      value={zone[field]}
                      onCommit={(value) => {
                        const size = { ...zone, [field]: value };
                        update(zone.key, item.x, item.z, size.widthM, size.depthM);
                      }}
                    />
                  ))}
                </div>
              )}
              {label && (
                <HStack>
                  <Button
                    variant="ghost"
                    size="sm"
                    label={zone ? (zone.widthM ? "刪除區域" : "刪除地點") : "還原原名"}
                    tooltip={zone ? "移除這個標註，保留原始掃描" : "恢復掃描時的名稱"}
                    icon={zone && <Icon icon={Trash2} />}
                    isDisabled={sending}
                    onClick={() => {
                      change({ labels: editLabel(values.labels, item.key) });
                      if (zone) select();
                    }}
                  />
                </HStack>
              )}
            </VStack>
          ) : (
            <VStack gap={2}>
              <Text type="label" weight="semibold">
                自訂區域
              </Text>
              {items
                .filter((i) => i.kind === "zone" && i.widthM > 0)
                .map((i) => (
                  <Button
                    key={i.key}
                    label={i.text || "尚未命名"}
                    tooltip={
                      (i.text || "尚未命名") +
                      " · " +
                      i.widthM.toFixed(2) +
                      " × " +
                      i.depthM.toFixed(2) +
                      " m"
                    }
                    icon={<Icon icon={SquareDashed} />}
                    onClick={() => select(i.key)}
                  />
                ))}
              {!items.some((i) => i.kind === "zone" && i.widthM > 0) && (
                <Text type="supporting" color="secondary">
                  用「框選區域」標出工作區、走道等範圍，保留原始掃描。
                </Text>
              )}
            </VStack>
          )}
        </VStack>
        <VStack gap={3} className={s.footer}>
          <div role="status">
            <Text type="label" color="secondary">
              {status}
            </Text>
          </div>
          <HStack gap={2} wrap="wrap">
            <Button
              label="儲存變更"
              tooltip={
                dirty && connected && !conflict && !invalid ? "將地圖名稱和標註同步到 Hub" : status
              }
              variant="primary"
              isDisabled={!dirty || !!invalid || !!conflict || !connected || sending}
              onClick={save}
            />
            {invalid && invalid !== label && (
              <Button label="前往補填" onClick={() => select(invalid.key)} />
            )}
            {dirty && (
              <Button label="捨棄草稿" variant="ghost" isDisabled={sending} onClick={discard} />
            )}
          </HStack>
        </VStack>
      </div>
    </div>
  );
}
