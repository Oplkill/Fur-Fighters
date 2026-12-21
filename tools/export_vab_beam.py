#!/usr/bin/env python3
"""Extract slots 133 and 1 of the authored effect atlas as PNG textures."""

import argparse
from pathlib import Path
import struct
import sys

from PIL import Image

PROJECT = Path(__file__).resolve().parents[1]


def export(source):
    sys.path.insert(0, str(source / "reversed-game/tools"))
    from ffatlas import PAGE_BYTES, read_atlas, linearize_page

    game = source / "orig_game/Fur Fighters"
    atlas = read_atlas((game / "PAKDATA/Level.pak").read_bytes())
    output = PROJECT / "generated/vab"
    output.mkdir(parents=True, exist_ok=True)
    for slot, filename in ((133, "beam-strip"), (1, "beam-impact")):
        row = atlas.sprite(atlas.slots()[slot])
        group = int(row["format"] == 5)
        page = row["page"] - (atlas.counts[0] if group else 0)
        raw = linearize_page(atlas.sections[group][page * PAGE_BYTES:(page + 1) * PAGE_BYTES])
        rgba = bytearray()
        for value, in struct.iter_unpack("<H", raw):
            if group:
                rgba.extend(((value >> 8 & 15) * 17, (value >> 4 & 15) * 17,
                             (value & 15) * 17, (value >> 12) * 17))
            else:
                rgba.extend(((value >> 10 & 31) * 255 // 31, (value >> 5 & 31) * 255 // 31,
                             (value & 31) * 255 // 31, 255 if value & 0x8000 else 0))
        image = Image.frombytes("RGBA", (256, 256), bytes(rgba))
        u, v = row["uv"]
        width, height = row["span"]
        if width <= 0 or height <= 0 or u + width > 256 or v + height > 256:
            raise ValueError(f"Invalid source texture region for effect slot {slot}")
        image.crop((u, v, u + width, v + height)).save(output / f"{filename}.png")
        print(f"Source slot {slot} -> {filename}.png ({width}x{height})")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    export(parser.parse_args().source_project)
