import json
import subprocess
import sys
from pathlib import Path

import pytest

from jbot_inference.reid_eval import evaluate

EXAMPLE = Path(__file__).parents[1] / "reid" / "synthetic.csv"


def run_cli(path: Path, limit: float = 0.01) -> dict:
    output = subprocess.check_output(
        [sys.executable, "-m", "jbot_inference.reid_eval", str(path), "--max-fpir", str(limit)],
        text=True,
    )
    return json.loads(output)["variants"]


def test_open_set_rejects_ties_and_freezes_validation_threshold() -> None:
    variants = run_cli(EXAMPLE)
    fused = variants["fused"]
    assert fused["val"]["FPIR"] == 0
    assert fused["test"] == {
        "known": 2,
        "unknown": 2,
        "rank1": 1,
        "rank5": 1,
        "mAP": pytest.approx(11 / 12),
        "FPIR": 0.5,
        "TPIR": 0.5,
    }
    assert variants["face"]["test"]["rank5"] == 0.5
    assert variants["face"]["test"]["mAP"] == 0.25
    assert variants["body"]["test"]["rank1"] == 0.5
    assert variants["without_body"]["test"]["rank1"] == 1


def test_object_search_with_six_distractors(tmp_path: Path) -> None:
    path = tmp_path / "objects.csv"
    rows = [EXAMPLE.read_text().splitlines()[0]]
    for split in ("val", "test"):
        for i in range(7):
            rows.append(f"{split},{split}a,0,{split}{i},{i},,,,0.{i}")
            rows.append(f"{split},{split}b,,{split}{i},{i},,,,")
    path.write_text("\n".join(rows))
    result = run_cli(path)["object"]["test"]
    assert result["rank5"] == 0
    assert result["mAP"] == pytest.approx(1 / 7)
    assert result["FPIR"] == 0


@pytest.mark.parametrize(
    ("before", "after", "reason"),
    [
        ("test,t1", "test,v1", "reused"),
        ("0.9,", "nan,", "scores"),
        ("test,t1,C", "test,t1,Z", "no matching"),
        ("test,t4,,td,D,,,,", "", "one row"),
    ],
)
def test_invalid_benchmarks_fail(tmp_path: Path, before: str, after: str, reason: str) -> None:
    path = tmp_path / "invalid.csv"
    path.write_text(EXAMPLE.read_text().replace(before, after))
    with pytest.raises(ValueError, match=reason):
        evaluate(path, 0.01)
