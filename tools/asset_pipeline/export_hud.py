#!/usr/bin/env python3
"""Export the prototype's HUD plaques and six portrait rigs as Godot assets."""

import argparse
import json
from pathlib import Path
import struct

from PIL import Image

from export_port_assets import PROJECT, TextureStore, load_readers, publish
from models import resolve_asset, write_player_model


def export_atlas(game, output):
    from ffatlas import PAGE_BYTES, linearize_page, read_atlas
    picture = read_atlas((game / "PAKDATA/Level.pak").read_bytes())
    pages = {}

    def decode(page):
        if page not in pages:
            group = int(page >= picture.counts[0])
            index = page - group * picture.counts[0]
            data = picture.sections[group][index * PAGE_BYTES:(index + 1) * PAGE_BYTES]
            pixels = bytearray()
            for word, in struct.iter_unpack("<H", linearize_page(data)):
                if group:
                    pixels.extend(((word >> 8 & 15) * 17, (word >> 4 & 15) * 17,
                                   (word & 15) * 17, (word >> 12) * 17))
                else:
                    pixels.extend(((word >> 10 & 31) * 255 // 31, (word >> 5 & 31) * 255 // 31,
                                   (word & 31) * 255 // 31, 255 if word & 32768 else 0))
            pages[page] = Image.frombytes("RGBA", (256, 256), pixels)
        return pages[page]

    def save_sprite(folder, name, slot):
        sprite = picture.sprite(picture.slots()[slot])
        x, y = sprite["uv"]
        w, h = sprite["span"]
        decode(sprite["page"]).crop((x, y, x + w, y + h)).save(folder / f"{name}.png")

    for name, slot in (("health", 62), ("progress", 63), ("ammo", 64), ("slot-prev-weapon", 73),
                       ("slot-next-weapon", 128), ("slot-prev-group", 130), ("slot-next-group", 127),
                       ("wet-footprint", 0x31)):
        save_sprite(output, name, slot)
    marks = output / "bullet-marks"
    marks.mkdir(exist_ok=True)
    for name, slot in (("chip", 0x0B), ("scuff", 0x24), ("dent", 0x23),
                       ("nick", 0x2A), ("glass", 0x71), ("dark-scuff", 0x26)):
        save_sprite(marks, name, slot)

    atlas = Image.new("RGBA", (256, 256 * picture.counts[1]))
    for index in range(picture.counts[1]):
        atlas.paste(decode(picture.counts[0] + index), (0, index * 256))
    atlas.save(output / "glyphs.png")
    lookup = struct.unpack("<5I", picture.sections[5])
    fonts = {}
    for style in (0, 2):
        start = lookup[style] * 780
        data = picture.sections[4][start:start + 780]
        height, = struct.unpack_from("<h", data, 768)
        glyphs = {}
        for code in range(32, 256):
            try:
                letter = bytes([code]).decode("cp1252")
            except UnicodeDecodeError:
                continue
            index = data[code]
            if index >= 128:
                continue
            width, page = data[256 + index], data[640 + index]
            if not width or (page == 255 and letter not in (" ", "\xa0")):
                continue
            u, v = struct.unpack_from("<2B", data, 384 + index * 2)
            glyphs[letter] = [width, u, v + 256 * page, page != 255]
        fonts[str(style)] = {"height": height, "glyphs": glyphs}
    (output / "glyphs.json").write_text(json.dumps(fonts, ensure_ascii=False) + "\n", encoding="utf-8")


def export(game, source, output):
    readers = load_readers(source)
    from ffplayer_animation import executable_reader

    export_atlas(game, output)
    read = executable_reader((game / "furfighters.exe").read_bytes())
    database = readers[1].read_tdb((game / "texdb.tdb").read_bytes())
    metadata = json.loads((source / "reversed-game/reports/player-animation-metadata.json").read_text())
    for index in range(6):
        entry = read(0x5A5DC8 + index * 24, 24).split(b"\0", 1)[0].decode("ascii")
        path = resolve_asset(game / "Skeletons", entry)
        key = f"head_{index}"
        folder = output / key
        folder.mkdir()
        write_player_model(
            game, path, key, {"character_index": index, "roles": {}},
            metadata["nominal_time_units_per_second"], database, readers, TextureStore, folder,
            selected_groups=(0,),
        )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--atlas-only", action="store_true")
    args = parser.parse_args()
    source = args.source.resolve(strict=True)
    output = PROJECT / "generated/hud"
    game = source / "orig_game/Fur Fighters"
    if args.atlas_only:
        load_readers(source)
        output.mkdir(parents=True, exist_ok=True)
        export_atlas(game, output)
    else:
        publish(output, lambda staging: export(game, source, staging))
