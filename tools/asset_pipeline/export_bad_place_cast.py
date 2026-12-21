#!/usr/bin/env python3
"""Convert the Bad Place's retained fox and NPC records to editable scenes."""

import argparse
import json
from pathlib import Path

from export_port_assets import TextureStore, load_readers, publish
from models import write_skeletons


PROJECT = Path(__file__).resolve().parents[2]
ASSETS = PROJECT / "generated"
OUTPUT = "bad_place_story"
MAP = "angkr_l3"


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def slug(reference):
    return reference.replace("\\", "/").lower().removesuffix(".skl").replace("/", "-")


def packed_model(key):
    return f'res://generated/{OUTPUT}/{key}/{key}.glb'


def bank_path(key):
    return f'res://generated/{OUTPUT}/{key}/{key}.json'


def bake(source, game):
    target = PROJECT / "scenes/bad_place/cast.tscn"
    if target.exists():
        raise FileExistsError(f"Preserve the editable scene before rebuilding {target}.")
    source_rows = read_json(ASSETS / MAP / "scene.json")
    retained = source / "lab/bad-place/scene"
    foxes = read_json(retained / "source-fox-masks.json")
    story = read_json(retained / "story-npcs.json")
    dependencies = read_json(source / "reversed-game/reports/bad-place-dependencies.json")
    if any(report["sha256"] != source_rows["source"]["sha256"] for report in (foxes, story, dependencies)):
        raise ValueError("Bad Place scene and actor records are from different revisions.")
    npcs = [row for row in story["records"] if row["index"] in {357, 721} and row["supported"]]
    references = {foxes["body_model"], *(row["model"] for row in npcs)}
    readers = load_readers(source)
    database = readers[1].read_tdb((game / "texdb.tdb").read_bytes())
    result = publish(ASSETS / OUTPUT, lambda work: write_skeletons(
        game, source, references, {}, database, readers, TextureStore, work, texture_overrides={}))
    if result["skeletons"] != len(references) or result["unresolved"]:
        raise ValueError(f"The Bad Place actors need all three authored rigs: {result}")
    body = slug(foxes["body_model"])
    clip_data = read_json(ASSETS / OUTPUT / body / f"{body}.json")
    events = {int(row["source_index"]): [int(sample[1]) & 3 for sample in row["samples"]]
              for row in clip_data["clips"] if any(int(sample[1]) & 3 for sample in row["samples"])}
    lines = ['[gd_scene format=3]', '',
             '[ext_resource type="PackedScene" path="res://scenes/bad_place/imps.tscn" id="imps"]',
             '[ext_resource type="PackedScene" path="res://scenes/bad_place/flight_queries.tscn" id="flight_queries"]',
             '[ext_resource type="Script" path="res://scripts/bad_place/bad_place.gd" id="room"]',
             '[ext_resource type="Script" path="res://scripts/machinery/story_actor.gd" id="story"]',
             '[ext_resource type="PackedScene" path="res://scenes/bad_place/fox_body.tscn" id="fox"]']
    for row in npcs:
        lines.append(f'[ext_resource type="PackedScene" path="{packed_model(slug(row["model"]))}" id="npc_{row["index"]}"]')
    for row in foxes["records"]:
        mask = row["mask"].lower().removesuffix(".r2").replace("/", "-")
        mask_file = f"models/{mask}/{mask}.glb"
        if not (ASSETS / mask_file).is_file():
            raise FileNotFoundError(mask_file)
        lines.append(f'[ext_resource type="PackedScene" path="res://generated/{mask_file}" id="mask_{row["index"]}"]')
    memories = [f'&"apos_{row["index"]:04d}": {row["persistent"]}' for row in dependencies["records"]
                if row["type"] == "4BD5"]
    lines += ['', '[node name="BadPlace" type="Node3D"]', 'script = ExtResource("room")',
              'memory_ids = Dictionary[StringName, int]({' + ', '.join(memories) + '})', '',
              '[node name="Imps" parent="." instance=ExtResource("imps")]', '',
              '[node name="FlightQueries" parent="." instance=ExtResource("flight_queries")]', '',
              '[node name="Foxes" type="Node3D" parent="."]', '']
    for row in foxes["records"]:
        index = row["index"]
        shift = row["runtime_matrix"][13] - row["matrix"][13]
        lines.extend([f'[node name="apos_{index:04d}" parent="Foxes" instance=ExtResource("fox")]',
                      f'max_health = {row["health"]}', f'constructed_height_offset = {shift:.9g}',
                      f'mask_model = ExtResource("mask_{index}")', f'mask_bone = {foxes["bone"]}',
                      f'mask_scale = {foxes["model_scale"]}', ''])
    lines += ['[node name="StoryActors" type="Node3D" parent="."]', '']
    for row in npcs:
        index = row["index"]
        shift = [row["constructor_matrix"][i] - row["matrix"][i] for i in (12, 13, 14)]
        identifier = f'apos_{index:04d}'
        lines.extend([f'[node name="{identifier}" type="Marker3D" parent="StoryActors"]',
                      'script = ExtResource("story")', f'placement_id = &"{identifier}"',
                      'construction_shift = Vector3(' + ', '.join(format(v, '.9g') for v in shift) + ')',
                      f'model_data_path = "{bank_path(slug(row["model"]))}"', '',
                      f'[node name="Model" parent="StoryActors/{identifier}" instance=ExtResource("npc_{index}")]', ''])
    lines.extend(['[node name="Voice" type="AudioStreamPlayer" parent="."]', 'bus = &"Cinematic"', '',
                  '[node name="Captions" type="CanvasLayer" parent="."]', 'layer = 8', '',
                  '[node name="Subtitle" type="Label" parent="Captions"]', 'visible = false',
                  'anchor_left = 0.08', 'anchor_top = 0.80', 'anchor_right = 0.92', 'anchor_bottom = 0.95',
                  'horizontal_alignment = 1', 'vertical_alignment = 1', 'autowrap_mode = 2', ''])
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text('\n'.join(lines), encoding="utf-8")
    body_scene = target.with_name("fox_body.tscn")
    if body_scene.exists():
        return
    template = (PROJECT / "scenes/meer/guardian.tscn").read_text(encoding="utf-8")
    template = template.replace(
        "res://generated/meer/enemies-20thdfox/enemies-20thdfox.glb", packed_model(body))
    event_rows = [f'{clip}: PackedInt32Array(' + ', '.join(str(event) for event in samples) + ')'
                  for clip, samples in events.items()]
    start = template.index('shot_events = ')
    end = template.index('\n\n[node ', start)
    body_scene.write_text(template[:start] + 'shot_events = Dictionary[int, PackedInt32Array]({\n'
                          + ',\n'.join(event_rows) + '\n})' + template[end:], encoding="utf-8")
    print(f"{len(foxes['records'])} masked Foxes, {len(npcs)} story actors, {len(events)} dual-pistol clips")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    parser.add_argument("game_directory", type=Path)
    args = parser.parse_args()
    bake(args.source_project.resolve(), args.game_directory.resolve())
