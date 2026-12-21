#!/usr/bin/env python3
"""Convert the authored C749 arena cast, fish, moving water and speech tables."""

import argparse
import hashlib
import json
from pathlib import Path
import struct
import sys

from export_homew_cinematic_media import casefold_child
from export_gwynth import write_cast
from media import static_tables
from navigation import replace_json


def export(source, game, generated, output):
    sys.path.insert(0, str(source / "reversed-game/tools"))
    from fftool import read_pak

    key = "dam_bs"
    scene = json.loads((generated / key / "scene.json").read_text(encoding="utf-8"))
    level_path = casefold_child(casefold_child(game, "Levels"), key + ".lpc")
    digest = hashlib.sha256(level_path.read_bytes()).hexdigest()
    p = scene["placements"]
    if (digest != scene["source"]["sha256"] or p[1]["actor_type"] != 0xC749
            or p[1]["parent"] != 3 or len(scene["paths"]) != 6
            or p[2]["actor_type"] != 0x8B1F or p[2]["parent"] != 17):
        raise ValueError("Juanita requires the matching C749 arena and WPTS export")
    actors, count = write_cast(source, game, output, scene, {0xC749: "bosses/mamma.skl"}, ("bosses/fishy.skl",))

    read = static_tables(game)
    path = casefold_child(casefold_child(game, "PAKDATA"), "Level.pak")
    atlas = read_pak(path.read_bytes())
    font_index = struct.unpack_from("<I", atlas[5], 4)[0]
    water_audit = json.loads((source / "lab/saving-juanita/scene/water.json").read_text(encoding="utf-8"))
    water, static_water = water_audit["records"]
    if (water_audit["level_sha256"] != digest or water["index"] != 2 or water["parent"] != 17
            or not water["supported"] or water["texture_index"] != static_water["texture_index"]):
        raise ValueError("Juanita's moving and static water texture identity changed")
    texture = "water/dam_bs/apos_0050.png"
    if not (generated / texture).is_file():
        raise ValueError("Export the shared bosswater image first")
    current = p[16]
    if current["actor_type"] != 0x8A97 or current["parent"] is not None or current["flags"] != 1:
        raise ValueError("Unexpected Juanita current receiver")
    replace_json(output / "manifest.json", {
        "format": "prototype.juanita.v1", "source_sha256": digest, "models": actors,
        "fish": "bosses/fishy.skl",
        "font": atlas[4][font_index * 780:(font_index + 1) * 780].hex(),
        "control_lengths": read(0x59DFF4, 32).hex(),
        "player_bounds": [struct.unpack("<6f", read(0x5A8360 + i * 24, 24)) for i in range(6)],
        "water": {"matrix": water["matrix"], "size": water["dimensions"][:2], "tag": water["tag"],
                  "flags": water["flags"], "texture": "res://generated/" + texture},
        "current": {"matrix": current["matrix"], "size": [value / 128 for value in current["parameters"][:3]],
                    "strength": current["parameters"][3] / 128 * 0.06},
    })
    print(f"{len(actors)} cast placements and {count} SKL with two shared water surfaces")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", type=Path, required=True)
    parser.add_argument("--game-dir", type=Path, required=True)
    parser.add_argument("--generated", type=Path, default=Path("generated"))
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    source = args.source_project.resolve(strict=True)
    game = args.game_dir.resolve(strict=True)
    output = (args.output or args.generated / "bosses/dam_bs").resolve()
    if output.is_relative_to(source) or output.is_relative_to(game):
        parser.error("Juanita output must be outside the source project and assets")
    export(source, game, args.generated, output)


if __name__ == "__main__":
    main()
