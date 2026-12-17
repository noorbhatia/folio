"""Build Wikipedia "haystack" files around the eval books so a Folio library reaches ~250k passages, plus tagged Golden Sets.

    uv run haystack.py [--passages 250000] [--files-only N]

Each golden-tagged-*.jsonl item gains `"in"`: the 9 books plus some haystack files, so a question searches a 25k/100k-passage library.
Wikipedia text is CC BY-SA: everything lands in the git-ignored data/ folder.
"""

import argparse
import json
import random
import subprocess
from pathlib import Path

import pyarrow.parquet as pq

DATA = Path("data")
PARQUET = DATA / "wikipedia/20231101.simple/train-00000-of-00001.parquet"
CHARS_PER_PASSAGE = 900
PASSAGES_PER_FILE = 250
MIN_ARTICLE = 200
TAGGED = {"golden-tagged-25k.jsonl": 100, "golden-tagged-100k.jsonl": 400}  # haystack files per question


def download():
    if not PARQUET.exists():
        subprocess.run(["uvx", "--from", "huggingface_hub", "hf", "download", "wikimedia/wikipedia", "--repo-type", "dataset",
                        "--include", "20231101.simple/*", "--local-dir", str(DATA / "wikipedia")], check=True)


def build(max_passages, max_files):
    """Write articles into haystack/wiki-NNNN.md files of ~250 estimated passages; returns (file names, articles, characters)."""
    out = DATA / "haystack"
    out.mkdir(exist_ok=True)
    max_chars = max_passages * CHARS_PER_PASSAGE
    file_chars = PASSAGES_PER_FILE * CHARS_PER_PASSAGE
    names, articles, total, current = [], 0, 0, None
    for batch in pq.ParquetFile(PARQUET).iter_batches(batch_size=1000, columns=["title", "text"]):
        for row in batch.to_pylist():
            text = row["text"].strip()
            if len(text) < MIN_ARTICLE:
                continue
            if current is None:
                if len(names) == max_files or total >= max_chars:
                    return names, articles, total
                names.append(f"wiki-{len(names) + 1:04d}.md")
                current, size = (out / names[-1]).open("w"), 0
            section = f"# {row['title']}\n\n{text}\n\n"
            current.write(section)
            articles, size, total = articles + 1, size + len(section), total + len(section)
            if size >= file_chars:
                current.close()
                current = None
    if current:
        current.close()
    return names, articles, total


def tag(books, haystack):
    items = [json.loads(line) for line in (DATA / "golden.jsonl").read_text().splitlines() if line.strip()]
    for filename, count in TAGGED.items():
        if len(haystack) < count:
            raise SystemExit(f"{filename} needs {count} haystack files, only {len(haystack)} were written")
        with (DATA / filename).open("w") as f:
            for i, item in enumerate(items):
                picked = random.Random(i).sample(haystack, count)
                f.write(json.dumps({**item, "in": books + picked}, ensure_ascii=False) + "\n")


parser = argparse.ArgumentParser()
parser.add_argument("--passages", type=int, default=250000)
parser.add_argument("--files-only", type=int, help="write just the first N files (dry run; skips the tagged Golden Sets)")
args = parser.parse_args()

download()
names, articles, chars = build(args.passages, args.files_only)
if args.files_only is None:
    tag(sorted(p.name for p in (DATA / "docs").iterdir() if not p.name.startswith(".")), names)
print(f"{articles} articles, {len(names)} files, ~{chars // CHARS_PER_PASSAGE} estimated passages, {chars} characters")
