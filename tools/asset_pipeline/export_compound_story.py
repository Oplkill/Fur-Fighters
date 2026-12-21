#!/usr/bin/env python3
"""Bake the Compound Factions story rigs and their verified memory links."""

import argparse
from pathlib import Path

from export_bad_place_cast import ASSETS, PROJECT, read_json, slug
from export_port_assets import TextureStore, load_readers, publish
from models import write_skeletons


def bake(source, game):
    native = PROJECT / "scenes/compound/compound.tscn"
    if native.exists():
        raise FileExistsError("Preserve the editable Compound scene before reimporting.")
    report = read_json(source / "lab/compound-factions/scene/story-npcs.json")
    dependencies = read_json(source / "reversed-game/reports/compound-factions-dependencies.json")
    native_source = read_json(ASSETS / "dam_l1/scene.json")
    if any(item["sha256"] != native_source["source"]["sha256"] for item in (report, dependencies)):
        raise ValueError("Compound NPCs and authored events use different level revisions.")
    records = [row for row in report["records"] if row["index"] in {252, 253, 654} and row["supported"]]
    if len(records) != 3:
        raise ValueError("The two beavers and steamroller operator are required.")
    references = {row["model"] for row in records}
    readers = load_readers(source)
    database = readers[1].read_tdb((game / "texdb.tdb").read_bytes())
    result = publish(ASSETS / "compound_story", lambda folder: write_skeletons(
        game, source, references, {}, database, readers, TextureStore, folder, texture_overrides={}))
    if result["skeletons"] != len(references) or result["unresolved"]:
        raise ValueError(f"Required story rig failed conversion: {result}")
    lines = ['[gd_scene format=3]', '',
             '[ext_resource type="Script" path="res://scripts/compound/compound.gd" id="compound"]',
             '[ext_resource type="Script" path="res://scripts/machinery/story_actor.gd" id="story"]']
    for reference in sorted(references):
        key = slug(reference)
        lines.append(f'[ext_resource type="PackedScene" path="res://generated/compound_story/{key}/{key}.glb" id="{key}"]')
    memories = [f'&"apos_{row["index"]:04d}": {row["persistent"]}' for row in dependencies["records"] if row["type"] == "4BD5"]
    lines += ['', '[node name="Compound" type="Node3D"]', 'script = ExtResource("compound")',
              'memory_ids = Dictionary[StringName, int]({' + ', '.join(memories) + '})', '',
              '[node name="StoryActors" type="Node3D" parent="."]', '']
    for row in records:
        key = slug(row["model"])
        name = f'apos_{row["index"]:04d}'
        shift = [row["constructor_matrix"][i] - row["matrix"][i] for i in (12, 13, 14)]
        lines += [f'[node name="{name}" type="Marker3D" parent="StoryActors"]', 'script = ExtResource("story")',
                  f'placement_id = &"{name}"', 'construction_shift = Vector3(' + ', '.join(format(v, '.9g') for v in shift) + ')',
                  f'model_data_path = "res://generated/compound_story/{key}/{key}.json"', '',
                  f'[node name="Model" parent="StoryActors/{name}" instance=ExtResource("{key}")]', '']
    lines += ['[node name="Voice" type="AudioStreamPlayer" parent="."]', 'bus = &"Cinematic"', '',
              '[node name="Captions" type="CanvasLayer" parent="."]', 'layer = 8', '',
              '[node name="Subtitle" type="Label" parent="Captions"]', 'visible = false',
              'anchor_left = 0.08', 'anchor_top = 0.80', 'anchor_right = 0.92', 'anchor_bottom = 0.95',
              'horizontal_alignment = 1', 'vertical_alignment = 1', 'autowrap_mode = 2', '']
    native.parent.mkdir(parents=True, exist_ok=True)
    native.write_text('\n'.join(lines), encoding="utf-8")
    print(f"{len(records)} authored NPCs from {len(references)} rigs. {len(memories)} source memory links.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    parser.add_argument("game_directory", type=Path)
    args = parser.parse_args()
    bake(args.source_project.resolve(), args.game_directory.resolve())
