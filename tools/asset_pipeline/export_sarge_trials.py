#!/usr/bin/env python3
"""Export Sarge's authored motion and scene links for the four retained trials."""

import argparse
import json
from pathlib import Path

from export_port_assets import TextureStore, load_readers, publish
from models import write_skeletons


PROJECT = Path(__file__).resolve().parents[2]
ASSETS = PROJECT / "generated"
TRIALS = {
    "dam_hb": (89, 95, 100, 178, 177, range(13, 19)),
    "angkr_hb": (54, 60, 65, 140, 142, range(10, 16)),
    "dino_l3": (306, 312, 317, 588, 303, range(18, 24)),
    "space_l1": (658, 664, 669, 795, 796, range(64, 70)),
}


def write_trials():
    levels = PROJECT / "scenes/levels"
    directory = PROJECT / "scenes/sarge"
    directory.mkdir(parents=True, exist_ok=True)
    for key, info in TRIALS.items():
        level = levels / f"{key}.tscn"
        text = level.read_text(encoding="utf-8")
        if 'id="source_sarge_trial"' in text:
            raise FileExistsError("Preserve the editable Sarge trial before rebuilding.")
        placements = json.loads((ASSETS / key / "scene.json").read_text(encoding="utf-8"))["placements"]
        expected = (0x0E41, 0x25B7, 0xF3B3, 0x0E41, 0x73B0 if key == "dam_hb" else 0xA026)
        if any(placements[index]["actor_type"] != kind for index, kind in zip(info, expected)):
            raise ValueError(f"Source bindings differ in {key}.")
        rows = ["[gd_scene load_steps=3 format=3]", "",
                '[ext_resource type="Script" path="res://scripts/minigames/sarge_trial.gd" id="trial"]',
                '[ext_resource type="PackedScene" path="res://generated/sarge/sarge/sarge.glb" id="sarge"]',
                "", '[node name="SargeTrial" type="Node3D"]', 'script = ExtResource("trial")',
                'model = ExtResource("sarge")']
        for name, index in zip(("demonstrator_id", "control_id", "comparator_id", "finale_id", "barrier_id"), info):
            rows.append(f'{name} = &"apos_{index:04d}"')
        rows.append("presentation_tracks = PackedInt32Array(" + ", ".join(map(str, info[-1])) + ")")
        rows += [f"has_hub_presentation = {str(key.endswith('_hb')).lower()}", "",
                 '[node name="Voice" type="AudioStreamPlayer" parent="."]', 'bus = &"Effects"', "",
                 '[node name="Interface" type="CanvasLayer" parent="."]', "layer = 3", "",
                 '[node name="Caption" type="Label" parent="Interface"]', "visible = false",
                 "anchor_top = 1.0", "anchor_right = 1.0", "anchor_bottom = 1.0",
                 "offset_top = -130.0", "offset_bottom = -38.0",
                 "horizontal_alignment = 1", "mouse_filter = 2", "",
                 '[node name="Controls" type="Label" parent="Interface"]', "visible = false",
                 "anchor_right = 1.0", "offset_top = 28.0", "offset_bottom = 58.0",
                 "horizontal_alignment = 1", "mouse_filter = 2", 'text = "PORT_SARGE_INPUT"', ""]
        scene = directory / f"{key}.tscn"
        with scene.open("x", encoding="utf-8") as output:
            output.write("\n".join(rows))
        reference = f'\n[ext_resource type="PackedScene" path="res://scenes/sarge/{key}.tscn" id="source_sarge_trial"]'
        pos = text.index("\n[sub_resource ")
        text = text[:pos] + reference + "\n" + text[pos:]
        text = text.rstrip() + '\n\n[node name="SargeTrial" parent="." instance=ExtResource("source_sarge_trial")]\n'
        level.write_text(text, encoding="utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    parser.add_argument("game_directory", type=Path)
    args = parser.parse_args()
    source = args.source_project.resolve()
    game = args.game_directory.resolve()
    readers = load_readers(source)
    texture_database = readers[1].read_tdb((game / "texdb.tdb").read_bytes())
    result = publish(ASSETS / "sarge", lambda output: write_skeletons(
        game, source, {"sarge.skl"}, {}, texture_database, readers, TextureStore, output, texture_overrides={}))
    if result["skeletons"] != 1 or result["unresolved"]:
        raise ValueError("The authored Sarge skeleton is unavailable.")
    write_trials()
    print("One authored Sarge skeleton and four editable trial scenes.")
