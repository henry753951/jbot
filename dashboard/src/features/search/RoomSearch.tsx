import { memo, useMemo, useState } from "react";
import { TextInput } from "@astryxdesign/core/TextInput";
import { Button } from "@astryxdesign/core/Button";
import type { RoomMap, MapLabel } from "../../gen/proto/jbot/v1/spatial_pb";
import { SemanticPlan } from "../../scene/SemanticPlan";
import { planBounds, planItems, planViewBox } from "../../scene/planGeometry";
import { InferenceBackend } from "../../gen/proto/jbot/v1/perception_pb";
import { topics, useTopicSelector } from "../../sync";
import { useSightings } from "./useSightings";
import s from "./RoomSearch.module.css";

const Floor = memo(SemanticPlan);
const translations = new Map(
  Object.entries({
    person: "人",
    bottle: "水瓶",
    backpack: "背包",
    chair: "椅子",
    laptop: "筆電",
    "cell phone": "手機",
    cup: "杯子",
    handbag: "手提包",
    book: "書",
    umbrella: "雨傘",
  }),
);
interface Props {
  room: RoomMap;
  labels: readonly MapLabel[];
  title: string;
  active: boolean;
}

export function RoomSearch({ room, labels, title, active }: Props) {
  const [query, search] = useState("");
  const [chosen, select] = useState<string>();
  const [flat, flatten] = useState(false);
  const [photos, setPhotos] = useState(false);
  const remote = useTopicSelector(
    topics.perceptionConfig,
    (c) => c?.backend === InferenceBackend.REMOTE,
  );
  const { phone, sightings } = useSightings(active ? room.id : "", photos && remote);

  const plan = useMemo(() => {
    const items = planItems(room, labels);
    const { width, height } = planBounds(items);
    return { items, box: planViewBox(items), unit: Math.max(width, height) / 46 };
  }, [room, labels]);
  const live = useMemo(
    () =>
      sightings.map((p) => ({
        ...p,
        text: translations.get(p.label) ?? p.label,
        defaultText: p.label,
      })),
    [sightings],
  );
  const q = query.trim().toLowerCase();
  const results = [...live, ...plan.items].filter(
    (i) => q && (i.text + " " + i.defaultText).toLowerCase().includes(q),
  );
  const focus = chosen
    ? [...live, ...plan.items].find((i) => i.key === chosen)
    : results.length === 1
      ? results[0]
      : undefined;
  const hero = live.find((p) => p.key === focus?.key)?.photo;
  const matched = new Set(results.map((i) => i.key));
  const unit = plan.unit;
  return (
    <main className={s.scene}>
      <aside>
        <small>{!active ? "已儲存地圖" : phone ? "● 手機定位中" : "等待手機定位"}</small>
        <h1>{title}</h1>
        <TextInput
          label="搜尋地圖"
          isLabelHidden
          placeholder="搜尋人、背包或地點"
          hasClear
          value={query}
          onChange={(value) => {
            search(value);
            select(undefined);
          }}
          width="100%"
        />
        <div className={s.choices}>
          {["人", "背包", "門"].map((t) => (
            <Button
              key={t}
              size="sm"
              label={t}
              onClick={() => {
                search(t);
                select(undefined);
              }}
            />
          ))}
          <Button
            size="sm"
            variant="ghost"
            tooltip={flat ? "傾斜地圖以查看空間位置" : "從正上方檢視平面圖"}
            label={flat ? "立體視角" : "俯視"}
            onClick={() => flatten(!flat)}
          />
        </div>
        {active && remote && (
          <div>
            <Button
              size="sm"
              tooltip={
                photos ? "停止接收影像並隱藏縮圖" : "接收遠端相機影像，顯示同一影格的物件裁圖"
              }
              label={photos ? "關閉現場縮圖" : "顯示現場縮圖"}
              onClick={() => setPhotos(!photos)}
            />
          </div>
        )}
        <p role="status">
          {focus
            ? focus.text + " · " + focus.x.toFixed(1) + " / " + focus.z.toFixed(1) + " m"
            : q
              ? results.length
                ? String(results.length) + " 筆符合"
                : "目前沒有符合的紀錄"
              : active
                ? "最近 60 秒 · " + String(live.length) + " 筆觀測"
                : "瀏覽已存地點與物件"}
        </p>
        <div className={s.results}>
          {(q ? results : live).map((i) => (
            <Button
              key={i.key}
              variant={focus?.key === i.key ? "secondary" : "ghost"}
              size="sm"
              label={
                i.text +
                " · " +
                ("atMs" in i
                  ? new Date(i.atMs).toLocaleTimeString("zh-TW", { hour12: false })
                  : i.x.toFixed(1) + " / " + i.z.toFixed(1) + " m")
              }
              onClick={() => select(i.key)}
            />
          ))}
        </div>
        {active && !live.length && (
          <small>開啟深度與物件偵測後，可查看手機最近觀測到的位置。</small>
        )}
      </aside>
      <div className={s.stage}>
        <div className={s.plane} data-flat={flat} data-focus={!!focus}>
          <Floor
            room={room}
            labels={labels}
            {...(focus ? { selected: focus.key } : {})}
            onSelect={select}
            onClear={() => {
              select(undefined);
              search("");
            }}
          />
          <svg className={s.overlay} viewBox={plan.box} aria-label="最近觀測位置">
            {phone && (
              <g
                transform={`translate(${String(phone.x)} ${String(phone.z)}) scale(${String(unit)})`}
                fill="var(--plan-accent)"
              >
                <circle r=".75" />
                <text y="1.8" textAnchor="middle" fontSize="1">
                  手機
                </text>
              </g>
            )}
            {live.map((p) => (
              <g
                key={p.key}
                className={s.dot}
                opacity={
                  focus?.key === p.key ? 0 : focus ? 0.15 : q && !matched.has(p.key) ? 0.25 : 1
                }
                transform={`translate(${String(p.x)} ${String(p.z)}) scale(${String(unit)})`}
              >
                <circle r=".42" />
                {p.photo && focus?.key !== p.key && (
                  <g className={s.photo}>
                    <path d="M0 -.5 V-1.9" stroke="currentColor" strokeWidth=".06" />
                    <image
                      href={p.photo}
                      x="-1.38"
                      y="-5.35"
                      width="2.76"
                      height="3.45"
                      preserveAspectRatio="xMidYMid slice"
                    />
                  </g>
                )}
                <text textAnchor="middle" y="-0.9" fontSize="1.1">
                  {p.text}
                </text>
              </g>
            ))}
            {focus && (
              <g
                key={focus.key}
                transform={`translate(${String(focus.x)} ${String(focus.z)}) scale(${String(unit)})`}
                className={s.beacon}
              >
                <circle r="1.35" fill="none" stroke="currentColor" strokeWidth=".08" />
                <circle r=".45" />
                <path d="M-.72 0 L-.22 -4 H.22 L.72 0Z" opacity=".24" />
                <path d="M0 0V-4" stroke="currentColor" strokeWidth=".08" />
                {hero && (
                  <g className={s.photo}>
                    <rect
                      x="-2.62"
                      y="-10.15"
                      width="5.24"
                      height="6.25"
                      fill="var(--plan-paper)"
                      stroke="currentColor"
                      strokeWidth=".065"
                    />
                    <image
                      href={hero}
                      x="-2.5"
                      y="-10"
                      width="5"
                      height="6"
                      preserveAspectRatio="xMidYMid slice"
                    />
                  </g>
                )}
                <text textAnchor="middle" y={hero ? "-2.3" : "-4.4"} fontSize="1.35">
                  {focus.text}
                </text>
              </g>
            )}
          </svg>
        </div>
      </div>
    </main>
  );
}
