import { expect, it } from "vitest";
import { gallery, shortlist } from "./gallery";

it("ranks known candidates without changing the order used by the map scan", () => {
  const before = [...gallery];
  const results = shortlist("person");
  expect(results.map((row) => row.place)).toEqual(["閱覽區靠窗座位", "電梯前廊", "實驗室入口"]);
  for (const row of results) expect(gallery).toContain(row);
  expect(gallery).toEqual(before);
});

it("rejects an absent target even with another bottle in the index", () => {
  expect(gallery.some((row) => row.kind === "bottle")).toBe(true);
  expect(shortlist("bottle")).toEqual([]);
});
