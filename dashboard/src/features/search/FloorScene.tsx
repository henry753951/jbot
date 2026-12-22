import { gallery, type Sighting } from "./gallery";
import s from "./SearchPresentation.module.css";

const rooms = [
  ["閱覽區", 24, 38, 270, 186],
  ["討論室", 294, 38, 184, 186],
  ["實驗室", 478, 38, 298, 186],
  ["置物櫃", 24, 308, 197, 140],
  ["電梯", 221, 308, 218, 140],
  ["茶水間", 439, 308, 337, 140],
] as const;

export function FloorScene({
  result,
  preview,
  cursor,
  busy,
  shortlist,
  onSelect,
}: {
  result: Sighting | undefined;
  preview: Sighting | undefined;
  cursor: number | undefined;
  busy: boolean;
  shortlist: Sighting[];
  onSelect: (record: Sighting) => void;
}) {
  const location = result?.location;
  const focus = location?.[0];
  return (
    <div
      className={s.map}
      style={
        location
          ? {
              translate:
                String((400 - location[1]) * 0.023) +
                "% " +
                String((240 - location[2]) * 0.042) +
                "%",
            }
          : undefined
      }
    >
      <svg
        viewBox="0 0 800 490"
        role="img"
        aria-label="三樓平面圖，閱覽區、討論室、實驗室、置物櫃、電梯及茶水間"
      >
        <defs>
          <pattern id="tiles" width="24" height="24" patternUnits="userSpaceOnUse">
            <path d="M0 24V0H24" fill="none" stroke="currentColor" opacity=".1" />
          </pattern>
          <g id="desk">
            <rect width="62" height="24" rx="3" />
            <rect x="5" y="28" width="20" height="11" rx="4" />
            <rect x="37" y="28" width="20" height="11" rx="4" />
          </g>
        </defs>
        <rect x="24" y="38" width="752" height="410" fill="url(#tiles)" />
        {rooms.map(([name, x, y, w, h], i) => (
          <g key={name} className={i === focus ? s.focus : s.room}>
            <rect x={x} y={y} width={w} height={h} />
            <text x={x + w / 2} y={y + h / 2 + 8}>
              {name}
            </text>
          </g>
        ))}
        <g stroke="currentColor" fill="none" strokeWidth="1.6" opacity=".38">
          {[46, 123, 200, 502, 588, 674].map((x) => (
            <use key={x} href="#desk" x={x} y="57" />
          ))}
          <rect x="320" y="62" width="132" height="36" rx="16" />
          {[336, 366, 396, 426].map((x) => (
            <rect key={x} x={x} y="47" width="13" height="10" rx="3" />
          ))}
          {[39, 65, 91, 117, 143, 169].map((x) => (
            <rect key={x} x={x} y="408" width="25" height="28" />
          ))}
          <path d="M246 441v-40h77v40zm0-40 77 40m0-40-77 40m91 0v-40h77v40zm0-40 77 40m0-40-77 40M454 408H738V324H762V432H454Z" />
          <circle cx="486" cy="360" r="22" />
          <circle cx="681" cy="361" r="22" />
          <path d="M34 150h33v65H34zM710 152h56v58h-56zm-54 0h32v58h-32z" />
        </g>
        <g stroke="currentColor" fill="none" strokeWidth="2.6">
          <path d="M24 245V38H776V448H24V287M294 38V224M478 38V224M221 308V448M439 308V448" />
          <path d="M24 224H194M236 224H343M385 224H523M565 224H776M24 308H80M122 308H276M383 308H532M574 308H776" />
        </g>
        <path
          d="M194 224v-42a42 42 0 0 1 42 42m107 0v-42a42 42 0 0 1 42 42m138 0v-42a42 42 0 0 1 42 42M80 308v42a42 42 0 0 0 42-42m410 0v42a42 42 0 0 0 42-42"
          stroke="currentColor"
          fill="none"
          opacity=".6"
        />
        <path d="M62 38H256M505 38H742M482 448H681" stroke="var(--ice)" strokeWidth="4" />
        <text x="402" y="274" className={s.hall}>
          中央走廊
        </text>
        <path fill="currentColor" d="M24 254l16 12-16 12Z" />
      </svg>
      {gallery.map((record, i) => {
        const selected = record === result;
        const candidate = shortlist.includes(record);
        const active = cursor === i || record === preview || selected;
        const [, x, y] = record.location;
        return (
          <div
            className={s.memory}
            key={record.time}
            style={{ left: String(x / 8) + "%", top: String(y / 4.9) + "%" }}
            data-active={active}
            data-muted={
              !active &&
              ((shortlist.length > 0 && !candidate) ||
                !!result ||
                (cursor !== undefined && i < cursor))
            }
            data-selected={selected}
          >
            <button
              type="button"
              className={s.thumb}
              disabled={busy || (!!result && !candidate)}
              onClick={() => onSelect(record)}
              aria-pressed={selected || preview === record}
              aria-label={record.place + " · " + record.time}
              title={record.place + " · " + record.time}
            >
              <img src={record.photo} alt="" />
            </button>
          </div>
        );
      })}
      {location && (
        <div
          key={location[1]}
          className={s.anchor}
          style={{
            left: String(location[1] / 8) + "%",
            top: String(location[2] / 4.9) + "%",
          }}
        >
          <div className={s.ring} />
          <div className={s.upright}>
            <div className={s.beam} />
          </div>
        </div>
      )}
    </div>
  );
}
