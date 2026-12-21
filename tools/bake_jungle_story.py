#!/usr/bin/env python3
"""Bake the Jungle's retained story-NPC constructor poses as editable scenes."""

import argparse
import json
from pathlib import Path

from upgrade_projectile_collision import PROJECT


EXPECTED = {321, 322, 323, 324, 325, 326, 356, 464, 627}


def bake(records):
    source = json.loads((PROJECT / "generated/angkr_l1/scene.json").read_text(encoding="utf-8"))
    if source["source"]["sha256"] != records["sha256"]:
        raise ValueError("Jungle story records are for a different level revision")
    actors = [row for row in records["records"] if row["index"] in EXPECTED and row["supported"]]
    if {actor["index"] for actor in actors} != EXPECTED:
        raise ValueError("Jungle story actor inventory is incomplete")
    assets = {row["model"]: row["model"].lower().removesuffix(".skl").replace("/", "-") for row in actors}
    lines = ['[gd_scene format=3]', '',
             '[ext_resource type="Script" path="res://scripts/jungle/jungle.gd" id="jungle"]',
             '[ext_resource type="Script" path="res://scripts/machinery/story_actor.gd" id="actor"]']
    for key in sorted(assets.values()):
        path = f"generated/jungle_story/{key}/{key}.glb"
        if not (PROJECT / path).is_file():
            raise FileNotFoundError(path)
        lines.append(f'[ext_resource type="PackedScene" path="res://{path}" id="{key}"]')
    lines.extend(['', '[node name="JungleStory" type="Node3D"]', 'script = ExtResource("jungle")',
                  'memory_ids = Dictionary[StringName, int]({&"apos_0615": 120, &"apos_0632": 121, &"apos_0647": 122})',
                  'retired_callbacks = Array[StringName]([&"apos_0612", &"apos_0613", &"apos_0614"])',
                  '', '[node name="StoryActors" type="Node3D" parent="."]', ''])
    for record in actors:
        placement = source["placements"][record["index"]]
        if placement["actor_type"] != record["type"] or placement["matrix"] != record["matrix"]:
            raise ValueError(f'Jungle APOS {record["index"]} mismatch')
        identity = f'apos_{record["index"]:04d}'
        key = assets[record["model"]]
        shift = [record["constructor_matrix"][i] - placement["matrix"][i] for i in range(12, 15)]
        lines.extend([f'[node name="Story_{identity}" type="Marker3D" parent="StoryActors"]',
                      'script = ExtResource("actor")', f'placement_id = &"{identity}"',
                      'construction_shift = Vector3(' + ", ".join(format(item, ".9g") for item in shift) + ")",
                      f'model_data_path = "res://generated/jungle_story/{key}/{key}.json"', '',
                      f'[node name="Model" parent="StoryActors/Story_{identity}" instance=ExtResource("{key}")]', ''])
    lines.extend(['[node name="Captions" type="CanvasLayer" parent="."]', 'layer = 3', '',
                  '[node name="Subtitle" type="Label" parent="Captions"]', 'visible = false',
                  'anchor_top = 1.0', 'anchor_right = 1.0', 'anchor_bottom = 1.0',
                  'offset_top = -110.0', 'offset_bottom = -30.0', 'horizontal_alignment = 1',
                  'vertical_alignment = 1', 'theme_override_font_sizes/font_size = 22', '',
                  '[node name="Voice" type="AudioStreamPlayer" parent="."]', 'bus = &"Effects"', '',
                  '[node name="MuzzleSource" type="Area3D" parent="."]', 'collision_layer = 0',
                  'collision_mask = 0', 'monitoring = false', 'monitorable = false', ''])
    directory = PROJECT / "scenes/jungle"
    directory.mkdir(exist_ok=True)
    with (directory / "jungle.tscn").open("x", encoding="utf-8") as scene:
        scene.write("\n".join(lines))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("story_records", type=Path)
    bake(json.loads(parser.parse_args().story_records.read_text(encoding="utf-8")))
