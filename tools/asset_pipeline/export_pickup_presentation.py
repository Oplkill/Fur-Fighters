#!/usr/bin/env python3
"""Convert the prototype's reflection image and crosshair/halo atlas sprites."""

import argparse
from pathlib import Path
import struct

from PIL import Image

from export_port_assets import PROJECT, load_readers


def export(source):
    _, fftool, _, _ = load_readers(source)
    from ffatlas import PAGE_BYTES, linearize_page, read_atlas

    game = source / "orig_game/Fur Fighters"
    output = PROJECT / "generated/pickup_presentation"
    output.mkdir(parents=True, exist_ok=True)
    (_, width, height, _), raw = fftool.read_spr((game / "bitmaps/refl.spr").read_bytes())
    rgb = bytes(channel for (word,) in struct.iter_unpack("<H", raw)
                for channel in ((word & 31) * 255 // 31, (word >> 5 & 31) * 255 // 31,
                                (word >> 10 & 31) * 255 // 31))
    Image.frombytes("RGB", (width, height), rgb).save(output / "pyramid-reflection.png")
    atlas = read_atlas((game / "PAKDATA/Level.pak").read_bytes())
    for name, slot in (("pyramid-halo", 1), ("reticle-world", 75), ("reticle-target", 74)):
        sprite = atlas.sprite(atlas.slots()[slot])
        group = int(sprite["format"] == 5)
        page = sprite["page"] - group * atlas.counts[0]
        raw = linearize_page(atlas.sections[group][page * PAGE_BYTES:(page + 1) * PAGE_BYTES])
        rgba = bytes(channel for (word,) in struct.iter_unpack("<H", raw) for channel in (
            ((word >> 8 & 15) * 17, (word >> 4 & 15) * 17, (word & 15) * 17, (word >> 12) * 17)
            if group else ((word >> 10 & 31) * 255 // 31, (word >> 5 & 31) * 255 // 31,
                           (word & 31) * 255 // 31, 255 if word & 32768 else 0)
        ))
        x, y = sprite["uv"]
        w, h = sprite["span"]
        Image.frombytes("RGBA", (256, 256), rgba).crop((x, y, x + w, y + h)).save(output / f"{name}.png")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    export(parser.parse_args().source.resolve(strict=True))
