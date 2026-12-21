#!/usr/bin/env python3
"""Export the late boss cast and read-only source parameter tables."""

import argparse
import hashlib
import json
from pathlib import Path
import struct
import sys

from export_homew_cinematic_media import casefold_child
from export_gwynth import write_cast
from media import asset_id, static_tables, table_string
from navigation import replace_json

LEVELS = ("space_bs", "dino_bs", "angkr_bs", "final_bs")


def export(source, game, generated, key, output):
    sys.path.insert(0, str(source / "reversed-game/tools"))
    from fftool import read_pak

    scene = json.loads((generated / key / "scene.json").read_text(encoding="utf-8"))
    layout = casefold_child(casefold_child(game, "Levels"), key + ".lpc")
    digest = hashlib.sha256(layout.read_bytes()).hexdigest()
    if digest != scene["source"]["sha256"]:
        raise ValueError(f"{key} requires the matching LPC export")
    read = static_tables(game)
    atlas = read_pak(casefold_child(casefold_child(game, "PAKDATA"), "Level.pak").read_bytes())
    font = struct.unpack_from("<I", atlas[5], 4)[0]
    data = {
        "format": "prototype.late_boss.v1",
        "level_key": key,
        "source_sha256": digest,
        "font": atlas[4][font * 780:(font + 1) * 780].hex(),
        "control_lengths": read(0x59DFF4, 32).hex(),
        "player_bounds": [struct.unpack("<6f", read(0x5A8360 + i * 24, 24)) for i in range(6)],
        "effect_ranges": [struct.unpack("<2f", read(0x5A03D8 + i * 8, 8)) for i in range(5)],
        "general_rates": struct.unpack("<4f", read(0x59B240, 16)),
    }
    actors = scene["placements"]
    placement_models = None
    if key == "space_bs":
        if [(actors[i]["actor_type"], actors[i]["parent"]) for i in (15, 11, 12, 13, 14)] != [
            (0x9047, 11), (0xBC3F, 12), (0xBC3F, 13), (0xBC3F, 14), (0xBC3F, None)
        ]:
            raise ValueError("Claude's authored phase chain changed")
        prop = "models/bearitems-claudome/bearitems-claudome.glb"
        stream = actors[155]
        if stream["actor_type"] != 0xF4B4 or stream["flags"] != 12:
            raise ValueError("Claude's authored stream owner changed")
        descriptor = stream["parameters"][1]
        slot, = struct.unpack("<I", read(0x5A0144 + descriptor * 4, 4))
        pointer, = struct.unpack("<I", read(0x5B4958 + slot * 4, 4))
        source_file = table_string(read, pointer)
        track = "audio/music/" + asset_id(Path(source_file).stem) + ".ogg"
        for dependency in (prop, track):
            if not (generated / dependency).is_file():
                raise ValueError(f"Export {dependency} before {key}")
        data.update({
            "health": struct.unpack("<4i", read(0x59B318, 16)),
            "reserves": struct.unpack("<4i", read(0x59B328, 16)),
            "hover_ticks": struct.unpack("<4i", read(0x59B338, 16)),
            "dome": {"path": "res://generated/" + prop, "bone": 2},
            "stream": {"id": stream["id"], "descriptor": descriptor, "slot": slot, "source_file": source_file,
                       "path": "res://generated/" + track},
        })
        cast = {0x9047: "bosses/claude.skl"}
    elif key == "dino_bs":
        if [(actors[i]["actor_type"], actors[i]["parent"]) for i in (24, 20, 21, 22, 23)] != [
            (0x66B6, 20), (0xDF05, 21), (0xDF05, 22), (0xDF05, 23), (0xDF05, None)
        ] or actors[108]["actor_type"] != 0xE195:
            raise ValueError("Esmerelda's authored callers or phase chain changed")
        shell_source = table_string(read, 0x59A500).replace("\\", "/").lower()
        shell_key = asset_id(Path(shell_source).with_suffix("").as_posix().replace("/", "-"))
        shell = f"models/{shell_key}/{shell_key}.glb"
        if not (generated / shell).is_file():
            raise ValueError(f"Export {shell} before {key}")
        data["shell"] = {"path": "res://generated/" + shell, "source": shell_source, "bone": 33}
        cast = {0x66B6: "bosses/esmerelda.skl", 0xE195: "npc/mrs_bung_rec.skl"}
    elif key == "angkr_bs":
        if [(actors[i]["actor_type"], actors[i]["parent"]) for i in (13, 14)] != [
            (0xB909, 12), (0x5379, 13)
        ] or actors[34]["actor_type"] != 0x9827 or actors[34]["parameters"][0] != 6:
            raise ValueError("Winnie and Mai's committed arena or transit changed")
        cast = {0xB909: "bosses/winnie.skl", 0x5379: "bosses/mai.skl"}
    elif key == "final_bs":
        if [(actors[i]["actor_type"], actors[i]["flags"], actors[i]["parent"]) for i in (121, 138)] != [
            (0x4152, 0, 139), (0x4152, 1, 133)
        ] or actors[136]["actor_type"] != 0x43A0:
            raise ValueError("Viggo's two authored roles or ending signal changed")
        vacancy = struct.unpack("<32f", read(0x5AC1D0, 128))
        off, on = (f"models/{model}/{model}.glb" for model in ("valveoff", "valveon"))
        for dependency in (off, on):
            if not (generated / dependency).is_file():
                raise ValueError(f"Export {dependency} before {key}")
        data["valves"] = {
            "offsets": [vacancy[i * 4:i * 4 + 3] for i in range(4)],
            "directions": [vacancy[16 + i * 4:19 + i * 4] for i in range(4)],
            "off": "res://generated/" + off,
            "on": "res://generated/" + on,
            "bone": 1,
        }
        data["gun"] = {"slot": 6, "muzzle_bone": 41}
        cast = {0x4152: "bosses/viggo.skl"}
        placement_models = {}
        for index in (154, 189, 190):
            actor = actors[index]
            if actor["actor_type"] != 0xE195:
                raise ValueError("Viggo's dialogue cast changed")
            name = scene["text"][actor["parameters"][0] - 1].replace("\\", "/")
            placement_models[actor["id"]] = "npc/" + Path(name).with_suffix(".skl").name.lower()
    else:
        raise ValueError(f"Unsupported late boss {key}")
    data["models"], count = write_cast(source, game, output, scene, cast, placement_models=placement_models)
    replace_json(output / "manifest.json", data)
    print(f"{key}: {len(data['models'])} cast placements, {count} authored SKL")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", type=Path, required=True)
    parser.add_argument("--game-dir", type=Path, required=True)
    parser.add_argument("--generated", type=Path, default=Path("generated"))
    parser.add_argument("--level", choices=LEVELS, required=True)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    source = args.source_project.resolve(strict=True)
    game = args.game_dir.resolve(strict=True)
    output = (args.output or args.generated / "bosses" / args.level).resolve()
    if output.is_relative_to(source) or output.is_relative_to(game):
        parser.error("Write the converted arena outside the source project and assets")
    export(source, game, args.generated, args.level, output)


if __name__ == "__main__":
    main()
