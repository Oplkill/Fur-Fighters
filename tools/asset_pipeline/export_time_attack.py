#!/usr/bin/env python3
"""Bake retained 4170 stopwatch placements and source time limits into Godot scenes."""

import argparse
import hashlib
import json
from pathlib import Path
import sys


PROJECT = Path(__file__).resolve().parents[2]
TARGETS = PROJECT / "scenes/time_attack"
GENERATED = PROJECT / "generated"


def bake(source, game):
    sys.path.insert(0, str(source / "reversed-game/tools"))
    import ffpickups
    from ffdeep import read_pgms
    from fftool import read_lpc

    defs = ffpickups.types((game / "furfighters.exe").read_bytes())
    files = {path.stem.lower(): path for path in (game / "Levels").glob("*") if path.suffix.lower() == ".lpc"}
    generated = json.loads((GENERATED / "navigation.json").read_text(encoding="utf-8"))["levels"]
    TARGETS.mkdir(parents=True, exist_ok=True)
    total = 0
    for key, level in generated.items():
        seconds = int(level.get("settings", {}).get("time attack", 0))
        if not seconds:
            continue
        scene = json.loads((GENERATED / key / "scene.json").read_text(encoding="utf-8"))
        owner = [row for row in scene["placements"] if row["actor_type"] == 0x4170]
        if not owner:
            continue
        if len(owner) != 1:
            raise ValueError(f"{key} has multiple stopwatch placements.")
        original = files[key]
        raw = original.read_bytes()
        if hashlib.sha256(raw).hexdigest() != scene["source"]["sha256"]:
            raise ValueError(f"Stopwatch source differs from the level data for {key}.")
        row, = (row for row in ffpickups.placements(original, defs, include_other=True) if row["pickup_id"] == 39)
        section = next(data for tag, _, data in read_lpc(raw) if tag == b"PGMS")
        result = ffpickups.ground_pickup(read_pgms(section), row)
        delta = ", ".join(format(value - src, ".9g") for value, src in zip(result["position"], row["position"]))
        level_scene = PROJECT / "scenes/levels" / f"{key}.tscn"
        text = level_scene.read_text(encoding="utf-8")
        if 'id="source_time_attack"' in text or (TARGETS / level_scene.name).exists():
            raise FileExistsError(f"Preserve the authored stopwatch scene for {key}.")
        content = [
            "[gd_scene format=3]", "",
            '[ext_resource type="Script" path="res://scripts/time_attack.gd" id="clock"]',
            '[ext_resource type="PackedScene" path="res://generated/models/items-stopwatch/items-stopwatch.glb" id="model"]',
            "", '[node name="TimeAttack" type="Node3D"]', 'script = ExtResource("clock")',
            f'placement_id = &"{owner[0]["id"]}"', f'duration_ticks = {seconds * 30}',
            f'native_level_id = {level["level_id"]}', f'ground_offset = Vector3({delta})', "",
            '[node name="Model" parent="." instance=ExtResource("model")]', "",
        ]
        (TARGETS / level_scene.name).write_text("\n".join(content), encoding="utf-8")
        reference = f'\n[ext_resource type="PackedScene" path="res://scenes/time_attack/{key}.tscn" id="source_time_attack"]'
        index = text.index("\n[sub_resource ")
        text = text[:index] + reference + "\n" + text[index:]
        instance = '\n[node name="TimeAttack" parent="." instance=ExtResource("source_time_attack")]\n'
        level_scene.write_text(text.rstrip() + "\n" + instance, encoding="utf-8")
        total += 1
    print(f"{total} editable grounded Time Attack placements.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    parser.add_argument("game_directory", type=Path)
    args = parser.parse_args()
    bake(args.source_project.resolve(), args.game_directory.resolve())
