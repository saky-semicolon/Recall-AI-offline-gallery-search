"""Builds everything under assets/model and assets/places.

Downloads are pinned to a commit and checked against SHA-256 digests. Run:

    python -m venv .venv && .venv/bin/pip install -r tools/requirements.txt
    .venv/bin/python tools/prepare_assets.py
"""
import argparse
import hashlib
import io
import json
import pathlib
import re
import shutil
import urllib.request
import zipfile

import numpy as np
import onnxruntime as ort
from tokenizers import Tokenizer

from export_onnx import export, halve_weights
from quantize import quantize_weights

ROOT = pathlib.Path(__file__).resolve().parent.parent
MODEL_URL = "https://huggingface.co/timm/MobileCLIP2-S2-OpenCLIP/resolve/ac6b37c8fc40b62b623d09ed228a6f0c9bc29fe6/"
MODEL_FILES = {
    "open_clip_model.safetensors": "92f6bdcf3665a31eb05b83e41e3de665055a9dfe2f8ed8274fcf7ee08c692d68",
    "open_clip_config.json": "e3b764439eccd2dcd77308978093f6b91cf0a7653606c9c2e758a43b375f7bb6",
}
TOKENIZER_URL = "https://huggingface.co/Xenova/mobileclip_s2/resolve/0c311c620b36a2270b851db7bef9135f3eaae5d7/tokenizer.json"
TOKENIZER_SHA = "72ed5c96db5729294468543e4bc75fce14ca63f58e37300290189ba1c1e52b85"
# The weights are covered by this agreement, which must travel with them.
LICENSE_URL = "https://huggingface.co/apple/MobileCLIP2-S2/resolve/72424e7025436db18f15c3eff6ee8c7c15ad4481/LICENSE"
LICENSE_SHA = "30c59d255d2b4075ba11b81ce5aa0109c28d28138d66d52f7f5d8cbba814df8b"
# GeoNames is republished daily, so it has no stable digest.
GEONAMES_URL = "https://download.geonames.org/export/dump/"

DOCUMENTS = [
    "a photo of a receipt", "a scanned document", "a photo of a paper document with text",
    "a certificate", "an invoice", "a photo of a passport or identity card",
    "a ticket or boarding pass", "a printed form", "a letter on paper",
    "handwritten notes on paper", "a page of a book",
]
OTHER = [
    "a photo of a person", "a photo of a group of people", "a landscape photo",
    "a photo of food", "a photo of an animal", "a photo of a building", "a photo of a street",
    "a photo of an object", "a photo of a room", "a photo of a vehicle", "a photo of a sign",
    "a photo taken outdoors", "a person holding a paper", "a person reading a book",
]


def sha256(path: pathlib.Path) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as file:
        while block := file.read(1 << 20):
            digest.update(block)
    return digest.hexdigest()


def fetch(url: str, target: pathlib.Path, expected: str | None) -> pathlib.Path:
    if not (target.exists() and (expected is None or sha256(target) == expected)):
        print("downloading", url)
        target.parent.mkdir(parents=True, exist_ok=True)
        with urllib.request.urlopen(url) as response, open(target, "wb") as file:
            shutil.copyfileobj(response, file)
    if expected is not None and sha256(target) != expected:
        target.unlink()
        raise SystemExit(f"Checksum mismatch for {url}")
    return target


def embed(session: ort.InferenceSession, tokenizer: Tokenizer, text: str) -> np.ndarray:
    ids = np.zeros((1, 77), np.int64)
    tokens = tokenizer.encode(text).ids
    ids[0, : len(tokens)] = tokens
    vector = session.run(None, {"input_ids": ids})[0][0]
    return vector / np.linalg.norm(vector)


def build_model(cache: pathlib.Path, out: pathlib.Path) -> None:
    out.mkdir(parents=True, exist_ok=True)
    folder = cache / "mobileclip2_s2"
    files = {name: fetch(MODEL_URL + name, folder / name, digest)
             for name, digest in MODEL_FILES.items()}
    vocabulary = fetch(TOKENIZER_URL, folder / "tokenizer.json", TOKENIZER_SHA)
    shutil.copy(fetch(LICENSE_URL, folder / "LICENSE", LICENSE_SHA), out / "LICENSE.txt")
    export(str(files["open_clip_model.safetensors"]), str(files["open_clip_config.json"]),
           str(folder / "vision.onnx"), str(folder / "text.onnx"))
    halve_weights(str(folder / "vision.onnx"), str(out / "vision.onnx"))
    quantize_weights(str(folder / "text.onnx"), str(out / "text.onnx"))

    merges = json.loads(vocabulary.read_text("utf-8"))["model"]["merges"]
    merges = [m if isinstance(m, str) else " ".join(m) for m in merges]
    (out / "merges.txt").write_text("\n".join(merges) + "\n", "utf-8")

    session = ort.InferenceSession(str(out / "text.onnx"))
    tokenizer = Tokenizer.from_file(str(vocabulary))
    tokenizer.no_padding()
    prototypes = {
        key: [[round(float(v), 5) for v in embed(session, tokenizer, text)] for text in texts]
        for key, texts in {"document": DOCUMENTS, "other": OTHER}.items()
    }
    (out / "document_prototypes.json").write_text(json.dumps(prototypes, separators=(",", ":")))

    models = {name: {"bytes": (out / name).stat().st_size, "sha256": sha256(out / name)}
              for name in ("vision.onnx", "text.onnx")}
    version = hashlib.sha256(json.dumps(models, sort_keys=True).encode()).hexdigest()[:12]
    (out / "manifest.json").write_text(json.dumps(
        {"model": "MobileCLIP2-S2", "version": version, "files": models}, indent=2) + "\n")


def build_places(cache: pathlib.Path, out: pathlib.Path) -> None:
    out.mkdir(parents=True, exist_ok=True)
    get = lambda name: fetch(GEONAMES_URL + name, cache / "geo" / name, None)
    countries = {}
    for line in get("countryInfo.txt").read_text("utf-8").splitlines():
        if line and not line.startswith("#"):
            fields = line.split("\t")
            countries[fields[0]] = fields[4]
    regions = {}
    for line in get("admin1CodesASCII.txt").read_text("utf-8").splitlines():
        fields = line.split("\t")
        regions[fields[0]] = fields[1]

    cities = []
    with zipfile.ZipFile(get("cities15000.zip")) as archive:
        for line in io.TextIOWrapper(archive.open("cities15000.txt"), "utf-8"):
            f = line.rstrip("\n").split("\t")
            if f[7] in ("PPLX", "PPLH", "PPLQ", "PPLW"):
                continue  # Districts, and places that no longer exist.
            cities.append([
                f"{float(f[4]):.4f}", f"{float(f[5]):.4f}", f[14], f[1],
                regions.get(f"{f[8]}.{f[10]}", ""), countries.get(f[8], "")])
    # "Paris 16 Passy" is a district too, although it is listed as a city.
    names = {(city[3], city[5]) for city in cities}
    district = re.compile(r"(.+?) \d+\b")
    rows = ["\t".join(city) for city in cities
            if not ((m := district.match(city[3])) and (m[1], city[5]) in names)]
    (out / "cities.tsv").write_text("\n".join(rows) + "\n", "utf-8")
    print(len(rows), "cities")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--cache", type=pathlib.Path, default=ROOT / "build" / "asset_cache")
    parser.add_argument("--model-only", action="store_true", help="leave assets/places alone")
    args = parser.parse_args()
    cache = args.cache
    build_model(cache, ROOT / "assets" / "model")
    if not args.model_only:
        build_places(cache, ROOT / "assets" / "places")
    for path in sorted((ROOT / "assets").rglob("*.*")):
        print(f"{path.stat().st_size / 1e6:8.2f} MB  {path.relative_to(ROOT)}")
