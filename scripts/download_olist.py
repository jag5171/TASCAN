#!/usr/bin/env python3
"""Download the public Kaggle Olist dataset into data/raw.

The dataset itself is not redistributed by this kit. KaggleHub downloads the
current public dataset version from its source page.
"""
from pathlib import Path
import shutil
import kagglehub

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / "data" / "raw"


def main() -> None:
    DEST.mkdir(parents=True, exist_ok=True)
    source = Path(kagglehub.dataset_download("olistbr/brazilian-ecommerce"))
    csvs = list(source.rglob("*.csv"))
    if not csvs:
        raise SystemExit(f"No CSV files found under Kaggle download path: {source}")
    for src in csvs:
        dst = DEST / src.name
        shutil.copy2(src, dst)
        print(f"copied {src.name} -> {dst}")
    print(f"Dataset ready in {DEST}")


if __name__ == "__main__":
    main()
