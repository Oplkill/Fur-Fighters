#!/usr/bin/env python3
"""Convert the source SNOW1.SPR to an RGBA PNG for the A56C fields."""

import argparse
from pathlib import Path
import struct
import sys

from PIL import Image


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", type=Path, required=True)
    parser.add_argument("--game-dir", type=Path, required=True)
    parser.add_argument("--target-project", type=Path, required=True)
    args = parser.parse_args()
    source = args.source_project.resolve(strict=True)
    target = args.target_project.resolve(strict=True)
    if target.is_relative_to(source):
        parser.error("Output must be outside the source project.")
    sys.path.insert(0, str(source / "reversed-game/tools"))
    from fftool import read_spr

    (_, width, height, _), pixels = read_spr((args.game_dir / "bitmaps/SNOW1.SPR").read_bytes())
    if (width, height) != (8, 8) or len(pixels) != 128:
        raise ValueError("The A56C source sprite did not match its prepared dimensions")
    rgba = bytearray()
    for (value,) in struct.iter_unpack("<H", pixels):
        rgb = (value & 31, value >> 5 & 31, value >> 10 & 31)
        rgba.extend([*(channel * 255 // 31 for channel in rgb), 255 if any(rgb) else 0])
    folder = target / "generated/effects/scripted"
    folder.mkdir(parents=True, exist_ok=True)
    Image.frombytes("RGBA", (width, height), bytes(rgba)).save(folder / "snow1.png")


if __name__ == "__main__":
    main()
