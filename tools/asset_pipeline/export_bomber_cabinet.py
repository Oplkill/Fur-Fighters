#!/usr/bin/env python3
"""Convert the source private cabinet sprites and round table to Godot resources."""

import argparse
import hashlib
import json
from pathlib import Path
import struct

from PIL import Image

from export_port_assets import load_readers, publish


PROJECT = Path(__file__).resolve().parents[2]


def export(source, game, output):
    load_readers(source)
    from fftool import read_chb, read_spr
    from ffplayer_animation import executable_reader

    report = json.loads((source / "reversed-game/reports/bomber-source.json").read_text(encoding="utf-8"))
    read = executable_reader((game / "furfighters.exe").read_bytes())
    if hashlib.sha256(read(0x4D9449, report["initializer_bytes"])).hexdigest() != report["initializer_sha256"]:
        raise ValueError("The round table belongs to a different initializer.")
    sprites = {}
    archive = (game / "bombersubgame.chb").read_bytes()
    for entry in read_chb(archive):
        name = Path(entry.name.replace("\\", "/")).stem.casefold()
        if name in sprites and sprites[name] != entry.payload:
            raise ValueError(f"Different sprites share {name}.")
        sprites[name] = entry.payload
    for name, data in sprites.items():
        (flags, width, height, reserved), pixels = read_spr(data)
        if flags != 1 or reserved or len(pixels) != width * height * 2:
            raise ValueError(f"Unexpected cabinet sprite {name}.")
        rgba = bytearray()
        for (pixel,) in struct.iter_unpack("<H", pixels):
            for shift in (10, 5, 0):
                channel = (pixel >> shift) & 31
                rgba.append((channel << 3) | (channel >> 2))
            rgba.append(255 if pixel & 0x8000 else 0)
        Image.frombytes("RGBA", (width, height), bytes(rgba)).save(output / f"{name}.png")
    return sorted(sprites), report["rounds"]


def write_cabinet(names, rounds):
    output = PROJECT / "scenes/rumpus_room/bomber_cabinet.tscn"
    layout = ["[gd_scene format=3]", "",
              '[ext_resource type="Script" path="res://scripts/rumpus_room/bomber_cabinet.gd" id="cabinet"]',
              '[ext_resource type="Script" path="res://scripts/rumpus_room/bomber_display.gd" id="game"]']
    for name in names:
        layout.append(f'[ext_resource type="Texture2D" path="res://generated/bomber/{name}.png" id="{name}"]')
    assets = ", ".join(f'&"{name}": ExtResource("{name}")' for name in names)
    maps = ", ".join("PackedInt32Array(" + ", ".join(str(value) for column in area for value in column) + ")" for area in rounds)
    layout += ["", '[node name="BomberCabinet" type="Node" ]', 'script = ExtResource("cabinet")', "",
               '[node name="Screen" type="SubViewport" parent="."]', "size = Vector2i(128, 128)",
               "render_target_update_mode = 0", "gui_disable_input = true", "",
               '[node name="Game" type="Node2D" parent="Screen"]', "texture_filter = 1",
               'script = ExtResource("game")', f"sprites = Dictionary[StringName, Texture2D]({{{assets}}})",
               f"rounds = Array[PackedInt32Array]([{maps}])", ""]
    with output.open("x", encoding="utf-8") as scene:
        scene.write("\n".join(layout))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    parser.add_argument("game_directory", type=Path)
    args = parser.parse_args()
    names, rounds = publish(PROJECT / "generated/bomber", lambda output: export(
        args.source_project.resolve(), args.game_directory.resolve(), output))
    write_cabinet(names, rounds)
    print(f"{len(names)} localized and common PNG sprites. {len(rounds)} editable round tables.")
