#!/usr/bin/env python3
"""Export the source credits rows, glyphs and music reference without playback."""

import argparse
import hashlib
import json
from pathlib import Path
import struct
import sys

from export_homew_cinematic_media import casefold_child
from media import table_string


def export(source, game, output):
    sys.path.insert(0, str(source / "reversed-game/tools"))
    from PIL import Image
    from ffatlas import PAGE_BYTES, linearize_page, read_atlas
    from ffplayer_animation import EXPECTED_SHA256, executable_reader

    executable = casefold_child(game, "furfighters.exe").read_bytes()
    if hashlib.sha256(executable).hexdigest() != EXPECTED_SHA256:
        raise ValueError("Credits executable identity mismatch")
    read = executable_reader(executable)
    rows = []
    for i in range(256):
        left, right, kind, _ = struct.unpack("<4I", read(0x59B658 + i * 16, 16))
        if kind == 3:
            break
        if kind not in (0, 1, 2):
            raise ValueError(f"Unknown credit row kind {kind} at index {i}")
        rows.append({
            "kind": kind,
            "left": table_string(read, left) if left else "",
            "right": table_string(read, right) if right and kind == 0 else "",
        })
    if len(rows) != 183 or kind != 3:
        raise ValueError("Credits terminator mismatch")

    path = casefold_child(casefold_child(game, "PAKDATA"), "Frontend.pak")
    atlas = read_atlas(path.read_bytes())
    fonts = []
    for lookup in (2, 4):
        index = struct.unpack_from("<I", atlas.sections[5], lookup * 4)[0]
        native = atlas.sections[4][index * 780:(index + 1) * 780]
        height = struct.unpack_from("<h", native, 768)[0]
        glyphs = {}
        for i, glyph in enumerate(native[1:256], start=1):
            try:
                char = bytes((i,)).decode("cp1252")
            except UnicodeDecodeError:
                continue
            advance = native[256 + glyph]
            uv = struct.unpack_from("<H", native, 384 + glyph * 2)[0]
            glyphs[char] = [advance, native[640 + glyph], uv & 255, uv >> 8]
        fonts.append({"height": height, "glyphs": glyphs})

    music_index = read(0x5A0204 + 5, 1)[0]
    name_ptr = struct.unpack("<I", read(0x5B4958 + music_index * 4, 4))[0]
    music = Path(table_string(read, name_ptr)).with_suffix(".ogg").name.lower()
    output.mkdir(parents=True, exist_ok=True)
    pages = []
    for i in range(atlas.counts[1]):
        raw = linearize_page(atlas.sections[1][i * PAGE_BYTES:(i + 1) * PAGE_BYTES])
        rgba = bytearray()
        for pixel, in struct.iter_unpack("<H", raw):
            rgba.extend(((pixel >> 8 & 15) * 17, (pixel >> 4 & 15) * 17,
                         (pixel & 15) * 17, (pixel >> 12) * 17))
        filename = f"glyphs_{i:02d}.png"
        Image.frombytes("RGBA", (256, 256), bytes(rgba)).save(output / filename)
        pages.append(filename)
    data = {
        "format": "prototype.credits.v1",
        "tables": {"rows": "0x59B658", "font_slots": [2, 4], "music_slot": 5},
        "terminator": kind,
        "rows": rows,
        "fonts": fonts,
        "pages": pages,
        "music": "audio/music/" + music,
    }
    (output / "manifest.json").write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", type=Path, required=True)
    parser.add_argument("--game-dir", type=Path, required=True)
    parser.add_argument("--output", type=Path, default=Path("generated/credits"))
    args = parser.parse_args()
    source = args.source_project.resolve(strict=True)
    game = args.game_dir.resolve(strict=True)
    output = args.output.resolve()
    if output.is_relative_to(source) or output.is_relative_to(game):
        parser.error("credits output must be outside the source project and assets")
    export(source, game, output)


if __name__ == "__main__":
    main()
