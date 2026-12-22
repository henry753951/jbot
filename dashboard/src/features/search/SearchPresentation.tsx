import { Tooltip } from "@astryxdesign/core/Tooltip";
import { useLayoutEffect, useEffect, useRef, useState } from "react";
import { flushSync } from "react-dom";
import { ArrowUpRight, Crosshair, Fullscreen, X, ImagePlus } from "lucide-react";
import { gallery, shortlist, type Sighting } from "./gallery";
import { FloorScene } from "./FloorScene";
import person from "./photos/person.jpg";
import bag from "./photos/bag.jpg";
import bottle from "./photos/bottle.jpg";
import s from "./SearchPresentation.module.css";

const targets = [
  { subject: "person", src: person, name: "小晴", description: "深色頭髮、黑色圓領上衣" },
  { subject: "bag", src: bag, name: "深藍背包", description: "深藍雙肩背包、前置口袋、黃色小標" },
  { subject: "bottle", src: bottle, name: "綠色水壺", description: "霧綠色瓶身、同色旋蓋" },
] as const;
type Target = (typeof targets)[number];
interface Query {
  target: Target;
  description: string;
  photo: File | null;
}
const initial: Query = { target: targets[0], description: targets[0].description, photo: null };
const stages = ["待命", "搜尋目標", "比對巡查紀錄", "整理候選", "完成"];

function movePhoto(change: () => void) {
  if (
    !Reflect.has(document, "startViewTransition") ||
    matchMedia("(prefers-reduced-motion: reduce)").matches
  ) {
    change();
    return;
  }
  document.startViewTransition(() => flushSync(change));
}

function Portrait({ query, onError }: { query: Query; onError?: () => void }) {
  const ref = useRef<HTMLImageElement>(null);
  useLayoutEffect(() => {
    if (!query.photo || !ref.current) return;
    const url = URL.createObjectURL(query.photo);
    ref.current.src = url;
    return () => URL.revokeObjectURL(url);
  }, [query.photo]);
  return (
    <img
      key={query.photo ? "custom" : query.target.subject}
      className={s.photo}
      ref={ref}
      src={query.photo ? undefined : query.target.src}
      onError={onError}
      alt={query.photo ? "本機參考照" : query.target.name}
    />
  );
}

function Comparison({ cursor }: { cursor: number }) {
  const current = gallery[cursor];
  return (
    <div className={s.compare}>
      <p>
        正在比對 {cursor + 1} / {gallery.length}
      </p>
      <div aria-hidden="true">
        {gallery.map((record, i) => (
          <img
            key={record.time}
            src={record.photo}
            alt=""
            data-checked={i <= cursor}
            data-current={i === cursor}
          />
        ))}
      </div>
      <p>
        {current?.place} · {current?.time}
      </p>
    </div>
  );
}

function Picker({
  current,
  onSubmit,
  onClose,
}: {
  current: Query;
  onSubmit: (query: Query) => void;
  onClose: () => void;
}) {
  const [draft, setDraft] = useState(current);
  const [error, setError] = useState("");
  const dialog = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const node = dialog.current;
    node?.focus();
  }, []);
  return (
    <div className={s.scrim}>
      <dialog
        open
        tabIndex={-1}
        ref={dialog}
        aria-labelledby="pick-title"
        className={s.dialog}
        onKeyDown={(e) => {
          if (e.key === "Escape") {
            e.preventDefault();
            onClose();
          }
        }}
      >
        <Tooltip content="關閉選擇器" touchTrigger="none">
          <button className={s.close} aria-label="關閉" onClick={onClose}>
            <X />
          </button>
        </Tooltip>
        <div className={s.visual} key={draft.target.subject}>
          <Portrait query={draft} onError={() => setError("無法讀取照片，請移除或重新選擇。")} />
        </div>
        <form
          onSubmit={(e) => {
            e.preventDefault();
            movePhoto(() => onSubmit(draft));
          }}
        >
          <small>01 &nbsp; / &nbsp; TARGET ACQUISITION</small>
          <h2 id="pick-title">搜尋目標</h2>
          <div className={s.choices}>
            {targets.map((target) => (
              <button
                type="button"
                key={target.subject}
                aria-pressed={draft.target === target}
                onClick={() => {
                  setError("");
                  setDraft({ target, description: target.description, photo: null });
                }}
              >
                {target.name}
              </button>
            ))}
          </div>
          <label>
            外觀描述
            <input
              value={draft.description}
              maxLength={90}
              onChange={(e) => setDraft({ ...draft, description: e.target.value })}
              placeholder="例如白上衣、黑長褲、深藍背包"
            />
          </label>
          <label className={s.file}>
            <ImagePlus size={18} />
            {draft.photo?.name ?? "加入參考照片"}
            <input
              type="file"
              accept="image/jpeg,image/png,image/webp"
              onChange={(e) => {
                const file = e.target.files?.[0];
                if (!file) return;
                e.target.value = "";
                if (
                  !["image/jpeg", "image/png", "image/webp"].includes(file.type) ||
                  file.size > 12 * 1024 * 1024
                ) {
                  setError("請選 12 MB 以內的 JPG、PNG 或 WebP。");
                  return;
                }
                setError("");
                setDraft({ ...draft, photo: file });
              }}
            />
          </label>
          {draft.photo && (
            <button
              type="button"
              onClick={() => {
                setError("");
                setDraft({ ...draft, photo: null });
              }}
            >
              移除照片
            </button>
          )}
          <p>{error || "離線模擬依所選範例展示結果。照片和描述只在本機預覽，尚未送入模型。"}</p>
          <button className={s.action} disabled={!!error} type="submit">
            開始模擬搜尋 <ArrowUpRight />
          </button>
        </form>
      </dialog>
    </div>
  );
}

export function SearchPresentation() {
  const [query, setQuery] = useState(initial);
  const [open, setOpen] = useState(false);
  const [stage, setStage] = useState(0);
  const [index, setIndex] = useState(0);

  const [expanded, setExpanded] = useState(false);
  const [fullscreenError, setFullscreenError] = useState(false);
  const busy = stage > 0 && stage < 4;
  const [cursor, setCursor] = useState(0);
  const [preview, setPreview] = useState<Sighting>();
  const rows = shortlist(query.target.subject);
  const result = stage === 4 ? rows[index] : undefined;

  useEffect(() => {
    if (!busy) return;
    if (stage === 2) {
      const timer = window.setTimeout(() => {
        if (cursor + 1 === gallery.length) setStage(3);
        else setCursor(cursor + 1);
      }, 450);
      return () => window.clearTimeout(timer);
    }
    const id = window.setTimeout(
      () => {
        if (stage === 1) movePhoto(() => setStage((n) => (n === stage ? n + 1 : n)));
        else setStage(stage + 1);
      },
      stage === 1 ? 2100 : 1300,
    );
    return () => window.clearTimeout(id);
  }, [busy, stage, cursor]);
  useEffect(() => {
    const change = () => setExpanded(!!document.fullscreenElement);
    document.addEventListener("fullscreenchange", change);
    return () => document.removeEventListener("fullscreenchange", change);
  }, []);
  function start(next: Query) {
    setQuery(next);
    setPreview(undefined);
    setCursor(0);
    setOpen(false);
    setStage(1);

    setIndex(0);
  }
  const title =
    stage === 0
      ? (preview?.place ?? "空間搜尋")
      : stage === 1
        ? query.photo
          ? "參考照片"
          : query.target.name
        : busy
          ? stages[stage]
          : (result?.place ?? "沒有符合紀錄");
  return (
    <div className={s.page} lang="zh-Hant" data-stage={stage} data-found={!!result}>
      <div className={s.stage} inert={open}>
        <header>
          <strong>
            FLOOR <span>/</span> 03
          </strong>
          <small>搜尋展示 &nbsp; · &nbsp; 模擬資料</small>
          {document.fullscreenEnabled && (
            <Tooltip
              content={expanded ? "離開全螢幕" : "全螢幕展示"}
              touchTrigger="none"
              placement="below"
            >
              <button
                aria-label={expanded ? "離開全螢幕" : "全螢幕"}
                onClick={() => {
                  void (
                    expanded
                      ? document.exitFullscreen()
                      : document.documentElement.requestFullscreen()
                  ).catch(() => setFullscreenError(true));
                }}
              >
                <Fullscreen size={19} />
              </button>
            </Tooltip>
          )}
          {fullscreenError && <span>無法切換全螢幕</span>}
        </header>
        <div className={s.scene}>
          <FloorScene
            result={result}
            preview={preview}
            cursor={stage === 2 ? cursor : undefined}
            busy={busy}
            shortlist={stage >= 3 ? rows : []}
            onSelect={(record) => {
              if (result) setIndex(rows.indexOf(record));
              else setPreview(record === preview ? undefined : record);
            }}
          />
          {!result && (
            <p aria-live="polite">
              {busy
                ? stage === 3
                  ? "整理候選紀錄"
                  : "三樓巡查影像"
                : preview
                  ? preview.place + " · " + preview.time
                  : "已索引 " + String(gallery.length) + " 筆巡查紀錄 · 點選照片查看"}
            </p>
          )}
        </div>
        <section className={s.story} key={stage}>
          <small>
            FLOOR &nbsp; 03 &nbsp; / &nbsp;{" "}
            {["STANDBY", "TARGET", "RETRIEVAL", "RANKING", "OBSERVATION"][stage]}
          </small>
          <h1 key={preview?.time ?? index} aria-live="polite">
            {title}
          </h1>
          {stage === 0 && preview ? (
            <div className={s.subject}>
              <div className={s.frame}>
                <img src={preview.photo} alt={preview.place} />
              </div>
              <div>
                <strong>巡查紀錄 · {preview.time}</strong>
                <p>三樓 ／ 模擬影像</p>
                <button className={s.reset} onClick={() => setPreview(undefined)}>
                  收合紀錄
                </button>
              </div>
            </div>
          ) : stage === 0 ? (
            <p>
              從一張照片、一段描述，
              <br />
              或一個曾經看過的目標開始。
            </p>
          ) : (
            <>
              <div className={s.subject}>
                {!open && (
                  <div className={s.frame}>
                    <Portrait query={query} />
                  </div>
                )}
                <div>
                  <strong>{query.photo ? "參考照片" : query.target.name}</strong>
                  {result && <p>最後觀測 · {result.time}</p>}
                  <p>{query.description}</p>
                </div>
              </div>
              {stage === 2 ? (
                <Comparison cursor={cursor} />
              ) : busy ? (
                <div className={s.track}>
                  <i />
                </div>
              ) : result ? (
                <div className={s.evidence} key={index}>
                  <p>
                    <b>{result.scores[0]}%</b> 候選相似度
                  </p>
                  <div>
                    {(query.target.subject === "person"
                      ? ["臉部", "身形", "衣著", "描述"]
                      : ["輪廓", "色彩", "細節", "描述"]
                    ).map((text, i) => (
                      <span key={text} style={{ animationDelay: String(i * 115) + "ms" }}>
                        {text} {result.scores[i + 1]}%
                      </span>
                    ))}
                  </div>
                  <div className={s.choices}>
                    {rows.map(({ place }, i) => (
                      <button key={place} aria-pressed={i === index} onClick={() => setIndex(i)}>
                        候選 0{i + 1}
                      </button>
                    ))}
                  </div>
                  <p>示意分數，待人工確認</p>
                </div>
              ) : (
                <p>沒有可信候選，已顯示全部巡查紀錄。</p>
              )}
            </>
          )}
          {busy ? (
            <button className={s.action} onClick={() => setStage(0)}>
              取消搜尋 <X size={18} />
            </button>
          ) : (
            <>
              <button className={s.action} onClick={() => setOpen(true)}>
                <Crosshair size={20} />
                {stage === 0 ? "選擇目標" : "新的搜尋"}
                <ArrowUpRight size={19} />
              </button>
              {stage === 4 && (
                <button
                  className={s.reset}
                  onClick={() => {
                    setQuery(initial);
                    setPreview(undefined);
                    setStage(0);
                  }}
                >
                  清除
                </button>
              )}
            </>
          )}
        </section>
      </div>
      {open && <Picker current={query} onClose={() => setOpen(false)} onSubmit={start} />}
    </div>
  );
}
