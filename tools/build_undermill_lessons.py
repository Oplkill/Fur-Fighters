#!/usr/bin/env python3
"""Attach the editable Undermill lesson cast using the retained source poses."""

import argparse
import json
from pathlib import Path

from export_level_memory import memory_property


ROOT = Path(__file__).resolve().parents[1]
MODEL_STEMS = {
    0x0B30: "bosses/newyk_bs/skeletons/npc-general/npc-general",
    0x0E41: "sarge/sarge/sarge",
}
SOURCE_TYPES = {0x0B30, 0x0E41}


def bake(source: Path) -> None:
    generated = ROOT / "generated"
    root = ROOT / "scenes"
    level = root / "levels/homew_l1.tscn"
    cast = root / "undermill/lessons.tscn"
    scene = json.loads((generated / "homew_l1/scene.json").read_text(encoding="utf-8"))
    evidence = json.loads((source / "lab/prototype-undermill/story-npcs.json").read_text(encoding="utf-8"))
    if evidence["sha256"] != scene["source"]["sha256"]:
        raise ValueError("Undermill lesson cast source revision changed")

    rows = [
        "[gd_scene format=3]",
        "",
        '[ext_resource type="Script" path="res://scripts/undermill/lessons.gd" id="lessons"]',
        '[ext_resource type="Script" path="res://scripts/undermill/lesson_actor.gd" id="actor"]',
    ]
    for kind, stem in MODEL_STEMS.items():
        if not (generated / f"{stem}.glb").is_file():
            raise FileNotFoundError(f"Convert the existing source model {stem} first")
        rows.append(f'[ext_resource type="PackedScene" path="res://generated/{stem}.glb" id="model_{kind}"]')
    rates = json.loads((generated / "bosses/newyk_bs/manifest.json").read_text(encoding="utf-8"))["general_rates"]
    rows.extend((
        "",
        '[node name="UndermillLessons" type="Node3D"]',
        'script = ExtResource("lessons")',
        memory_property(scene),
        f"general_rates = Array[float]({json.dumps(rates)})",
        "",
        '[node name="Cast" type="Node3D" parent="."]',
    ))
    used = set()
    for record in evidence["records"]:
        if record["type"] not in SOURCE_TYPES or not record["supported"]:
            continue
        index = record["index"]
        actor = scene["placements"][index]
        kind = record["type"]
        if actor["actor_type"] != kind or actor["flags"] != record["flags"] or actor["parent"] != record["parent"]:
            raise ValueError(f"Source cast placement {index} changed")
        offset = [actual - authored for actual, authored in zip(record["constructor_matrix"][12:15], actor["matrix"][12:15])]
        name = actor["id"]
        used.add(index)
        rows.extend((
            "",
            f'[node name="{name}" type="Marker3D" parent="Cast"]',
            'script = ExtResource("actor")',
            f'source_id = &"{name}"',
            f"source_index = {index}",
            f'model_data_path = "res://generated/{MODEL_STEMS[kind]}.json"',
            "construction_offset = Vector3(" + ", ".join(map(str, offset)) + ")",
            "",
            f'[node name="Model" parent="Cast/{name}" instance=ExtResource("model_{kind}")]',
        ))
    expected = {actor["index"] for actor in scene["placements"] if actor["actor_type"] in SOURCE_TYPES}
    if used != expected:
        raise ValueError(f"Missing Undermill cast placements {expected - used}")
    rows.extend((
        "",
        '[node name="Voice" type="AudioStreamPlayer" parent="."]',
        'bus = &"Cinematic"',
        "",
        '[node name="Captions" type="CanvasLayer" parent="."]',
        "layer = 8",
        "",
        '[node name="Subtitle" type="Label" parent="Captions"]',
        "visible = false",
        "anchor_left = 0.08",
        "anchor_top = 0.80",
        "anchor_right = 0.92",
        "anchor_bottom = 0.95",
        "horizontal_alignment = 1",
        "vertical_alignment = 1",
        "autowrap_mode = 2",
        "mouse_filter = 2",
        "",
    ))
    if not cast.exists():
        cast.parent.mkdir(parents=True, exist_ok=True)
        with cast.open("x", encoding="utf-8") as output:
            output.write("\n".join(rows))
    text = level.read_text(encoding="utf-8")
    if 'id="source_undermill_lessons"' not in text:
        index = text.index("[ext_resource ")
        resource = '[ext_resource type="PackedScene" path="res://scenes/undermill/lessons.tscn" id="source_undermill_lessons"]\n'
        node = '[node name="UndermillLessons" parent="." instance=ExtResource("source_undermill_lessons")]'
        level.write_text(text[:index] + resource + text[index:].rstrip() + "\n\n" + node + "\n", encoding="utf-8")
    print(f"Undermill lesson scene with {len(used)} source-rig placements")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    bake(parser.parse_args().source_project.resolve(strict=True))
