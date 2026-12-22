"""Build offline face scores from consented single-person photos, or time the bundled sample."""

import argparse
import csv
import hashlib
import sys
from pathlib import Path
from statistics import median
from time import perf_counter

import cv2
import numpy as np

from jbot_inference.reid_eval import SIGNALS

WEIGHTS = {
    "face_detection_yunet_2023mar.onnx": (
        "8f2383e4dd3cfbb4553ea8718107fc0423210dc964f9f4280604804ed2552fa4"
    ),
    "face_recognition_sface_2021dec.onnx": (
        "0ba9fbfa01b5270c96627c4ef784da859931e02f04419c829e83484087c34e79"
    ),
}


def models(directory: Path):
    paths = []
    for name, expected in WEIGHTS.items():
        path = directory / name
        if hashlib.sha256(path.read_bytes()).hexdigest() != expected:
            raise ValueError(f"Unexpected model checksum: {path}")
        paths.append(str(path))
    return cv2.FaceDetectorYN.create(paths[0], "", (320, 320)), cv2.FaceRecognizerSF.create(
        paths[1], ""
    )


def extract(image, detector, encoder):
    detector.setInputSize(image.shape[1::-1])
    _, faces = detector.detect(image)
    if faces is None or len(faces) != 1:
        return None
    embedding = encoder.feature(encoder.alignCrop(image, faces[0])).flatten()
    return embedding / np.linalg.norm(embedding)


def similarity(a, b):
    if a is None or b is None:
        return ""
    return float(np.clip((1 + a @ b) / 2, 0, 1))


def smoke(detector, encoder):
    import importlib.util

    spec = importlib.util.find_spec("ultralytics")
    if not spec or not spec.origin:
        raise RuntimeError("Ultralytics sample assets unavailable")
    image = cv2.imread(str(Path(spec.origin).parent / "assets/zidane.jpg"))
    if image is None:
        raise RuntimeError("Bundled sample image unavailable")
    left = image[:, :800]
    right = image[45:310, 870:1100]
    anchor = extract(right, detector, encoder)
    other = extract(left, detector, encoder)
    timings = []
    feature = None
    for _ in range(30):
        start = perf_counter()
        feature = extract(cv2.flip(right, 1), detector, encoder)
        timings.append((perf_counter() - start) * 1000)
    same, different = similarity(anchor, feature), similarity(anchor, other)
    if same == "" or different == "" or same <= different:
        raise RuntimeError("Sample face ordering failed")
    print(f"flip={same:.4f} other={different:.4f} median_ms={median(timings):.2f} n=30")


def build(manifest: Path, detector, encoder):
    samples = {}
    seen = set()
    with manifest.open(encoding="utf-8-sig", newline="") as source:
        rows = csv.DictReader(source)
        if rows.fieldnames != ["split", "role", "track", "identity", "path"]:
            raise ValueError("Expected split,role,track,identity,path")
        for row in rows:
            split, role, track, identity, filename = row.values()
            if split not in ("val", "test") or role not in ("query", "gallery"):
                raise ValueError(f"Invalid split or role at line {rows.line_num}")
            if not track or track in samples or (role == "gallery" and not identity):
                raise ValueError(f"Invalid ID at line {rows.line_num}")
            path = manifest.parent / filename
            fingerprint = hashlib.sha256(path.read_bytes()).digest()
            if fingerprint in seen:
                raise ValueError(f"Duplicate photo at line {rows.line_num}")
            seen.add(fingerprint)
            image = cv2.imread(str(path))
            if image is None:
                raise ValueError(f"Unreadable image at line {rows.line_num}")
            feature = extract(image, detector, encoder)
            if feature is None:
                print(f"Missing face evidence at line {rows.line_num}", file=sys.stderr)
            samples[track] = (split, role, identity, feature)
    writer = csv.writer(sys.stdout)
    writer.writerow(["split", "query", "truth", "gallery", "identity", *SIGNALS])
    for q, (split, role, truth, a) in samples.items():
        if role != "query":
            continue
        for g, (other, kind, identity, b) in samples.items():
            if other == split and kind == "gallery":
                writer.writerow([split, q, truth, g, identity, similarity(a, b), "", "", ""])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--weights", type=Path, default=Path("var/reid"))
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--smoke", action="store_true")
    mode.add_argument("--manifest", type=Path)
    args = parser.parse_args()
    if args.smoke:
        smoke(*models(args.weights))
    else:
        build(args.manifest, *models(args.weights))
