import bag from "./photos/bag.jpg";
import blackBag from "./photos/black-bag.jpg";
import entrance from "./photos/entrance.jpg";
import hall from "./photos/hall.jpg";
import laptop from "./photos/laptop.jpg";
import person from "./photos/person.jpg";
import travel from "./photos/travel.jpg";
import visitor from "./photos/visitor.jpg";
import water from "./photos/water.jpg";

export interface Sighting {
  kind: "person" | "bag" | "bottle" | "laptop";
  place: string;
  time: string;
  photo: string;
  // Room index (null for the corridor), then x/y in the 800 × 490 floor plan.
  location: readonly [number | null, number, number];
  // Simulated similarity to the same-category preset, followed by its four evidence scores.
  scores: readonly [number, number, number, number, number];
}

export const gallery: readonly Sighting[] = [
  {
    kind: "bag",
    place: "置物櫃旁",
    time: "14:21:30",
    photo: blackBag,
    location: [3, 65, 390],
    scores: [78, 89, 98, 54, 71],
  },
  {
    kind: "person",
    place: "閱覽區靠窗座位",
    time: "14:32:08",
    photo: person,
    location: [0, 79, 79],
    scores: [96, 98, 92, 97, 95],
  },
  {
    kind: "person",
    place: "閱覽區出口",
    time: "14:10:44",
    photo: visitor,
    location: [0, 218, 212],
    scores: [23, 13, 21, 36, 28],
  },
  {
    kind: "person",
    place: "電梯前廊",
    time: "14:26:51",
    photo: hall,
    location: [null, 282, 284],
    scores: [74, 56, 85, 94, 61],
  },
  {
    kind: "bag",
    place: "討論室長桌",
    time: "14:37:16",
    photo: bag,
    location: [1, 377, 75],
    scores: [95, 96, 99, 92, 93],
  },
  {
    kind: "person",
    place: "實驗室入口",
    time: "14:11:23",
    photo: entrance,
    location: [2, 546, 205],
    scores: [62, 82, 76, 32, 58],
  },
  {
    kind: "bag",
    place: "茶水間門口",
    time: "14:02:11",
    photo: travel,
    location: [5, 551, 323],
    scores: [57, 92, 12, 78, 46],
  },
  {
    kind: "laptop",
    place: "實驗室工作桌",
    time: "14:19:45",
    photo: laptop,
    location: [2, 705, 80],
    scores: [0, 0, 0, 0, 0],
  },
  {
    kind: "bottle",
    place: "茶水間流理臺",
    time: "14:33:11",
    photo: water,
    location: [5, 721, 396],
    scores: [28, 60, 12, 17, 30],
  },
];

export function shortlist(subject: Sighting["kind"]) {
  return gallery
    .filter((record) => record.kind === subject && record.scores[0] >= 50)
    .sort((a, b) => b.scores[0] - a.scores[0]);
}
