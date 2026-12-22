"""Evaluate precomputed query/gallery track similarities without a running hub."""

import argparse
import csv
import json
import math
from dataclasses import dataclass, field
from pathlib import Path
from statistics import fmean

SIGNALS = ("face", "body", "text", "object")


@dataclass
class Query:
    truth: str
    scores: dict[str, dict[str, float]] = field(default_factory=dict[str, dict[str, float]])


@dataclass
class Split:
    gallery: dict[str, str] = field(default_factory=dict[str, str])
    queries: dict[str, Query] = field(default_factory=dict[str, Query])

    def validate(self) -> None:
        labels = set(self.gallery.values())
        truths = {query.truth for query in self.queries.values()}
        if "" not in truths or len(truths) < 2:
            raise ValueError("each split needs both known and unknown queries")
        if not truths - {""} <= labels:
            raise ValueError("known query has no matching gallery identity")
        if any(query.scores.keys() != self.gallery.keys() for query in self.queries.values()):
            raise ValueError("each query needs one row per gallery track")


def read_pairs(path: Path) -> tuple[Split, Split]:
    splits = {"val": Split(), "test": Split()}
    tracks: dict[str, tuple[str, str]] = {}
    with path.open(encoding="utf-8-sig", newline="") as source:
        rows = csv.DictReader(source)
        if rows.fieldnames != ["split", "query", "truth", "gallery", "identity", *SIGNALS]:
            raise ValueError("unexpected CSV header")
        for row in rows:
            if None in row or None in row.values():
                raise ValueError(f"line {rows.line_num}: wrong number of columns")
            name, q, g = row["split"], row["query"], row["gallery"]
            if name not in splits or not q or not g or not row["identity"]:
                raise ValueError(f"line {rows.line_num}: invalid split or missing ID")
            for role, track in (("query", q), ("gallery", g)):
                if tracks.setdefault(track, (name, role)) != (name, role):
                    raise ValueError(f"track {track} reused across splits or roles")
            split = splits[name]
            query = split.queries.setdefault(q, Query(row["truth"]))
            identity = split.gallery.setdefault(g, row["identity"])
            if query.truth != row["truth"] or identity != row["identity"] or g in query.scores:
                raise ValueError(f"line {rows.line_num}: inconsistent label or duplicate pair")
            scores = {key: float(row[key]) for key in SIGNALS if row[key]}
            if any(not 0 <= score <= 1 for score in scores.values()):
                raise ValueError(f"line {rows.line_num}: expected scores in [0, 1]")
            query.scores[g] = scores
    for split in splits.values():
        split.validate()
    return splits["val"], splits["test"]


@dataclass(frozen=True)
class Ranking:
    known: bool
    best: float
    hits: list[int]
    ap: float


def rank(split: Split, signals: tuple[str, ...]) -> list[Ranking]:
    rankings: list[Ranking] = []
    for query in split.queries.values():
        candidates: list[tuple[float, str]] = []
        for track, scores in query.scores.items():
            available = [scores[key] for key in signals if key in scores]
            if available:
                candidates.append((fmean(available), track))
        candidates.sort(key=lambda pair: (-pair[0], pair[1]))
        hits = [
            i for i, (_, track) in enumerate(candidates, 1) if split.gallery[track] == query.truth
        ]
        positives = sum(label == query.truth for label in split.gallery.values())
        ap = sum(n / pos for n, pos in enumerate(hits, 1)) / positives if positives else 0.0
        rankings.append(
            Ranking(bool(query.truth), candidates[0][0] if candidates else -1, hits, ap)
        )
    return rankings


def calibrate(validation: list[Ranking], max_fpir: float) -> float:
    unknown = sorted((r.best for r in validation if not r.known), reverse=True)
    allowed = math.floor(max_fpir * len(unknown))
    if allowed == len(unknown) or unknown[allowed] < 0:
        return 0.0
    # A tie at the first forbidden score must reject the entire tied group.
    return math.nextafter(unknown[allowed], math.inf)


def metrics(rankings: list[Ranking], threshold: float) -> dict[str, float]:
    known = [r for r in rankings if r.known]
    unknown = [r for r in rankings if not r.known]
    return {
        "known": len(known),
        "unknown": len(unknown),
        "rank1": fmean(1 in r.hits for r in known),
        "rank5": fmean(any(pos <= 5 for pos in r.hits) for r in known),
        "mAP": fmean(r.ap for r in known),
        "FPIR": fmean(r.best >= threshold for r in unknown),
        "TPIR": fmean(r.best >= threshold and 1 in r.hits for r in known),
    }


def evaluate(path: Path, max_fpir: float) -> dict[str, object]:
    if not 0 <= max_fpir <= 1:
        raise ValueError("max-fpir must be in [0, 1]")
    val, test = read_pairs(path)
    active = tuple(
        key
        for key in SIGNALS
        if any(key in s for q in val.queries.values() for s in q.scores.values())
    )
    if not active:
        raise ValueError("validation has no scores")
    variants = {"fused": active, **{key: (key,) for key in active}}
    if len(active) > 2:
        for key in active:
            variants[f"without_{key}"] = tuple(other for other in active if other != key)
    report: dict[str, object] = {}
    for name, signals in variants.items():
        validation = rank(val, signals)
        threshold = calibrate(validation, max_fpir)
        report[name] = {
            "signals": signals,
            "threshold": threshold,
            "val": metrics(validation, threshold),
            "test": metrics(rank(test, signals), threshold),
        }
    return {"max_fpir": max_fpir, "variants": report}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pairs", type=Path)
    parser.add_argument("--max-fpir", type=float, default=0.01)
    args = parser.parse_args()
    try:
        report = evaluate(args.pairs, args.max_fpir)
    except (OSError, ValueError, csv.Error) as error:
        parser.error(str(error))
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
