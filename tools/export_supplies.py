#!/usr/bin/env python3
"""Bake authored E75C source reports as editable Godot supply scenes."""

import argparse
import json
from pathlib import Path


PROJECT = Path(__file__).resolve().parents[1]
ROOT = PROJECT / "scenes"
MODELS = PROJECT / "generated/models"
PROPERTY_NAMES = ("start_y_offset", "cast_distance", "ground_offset", "bob_spring", "collection_range")


def export(key, report):
    if not key.isidentifier():
        raise ValueError("Use an authored level key.")
    source = json.loads((PROJECT / f"generated/{key}/scene.json").read_text())
    data = json.loads(report.read_text())
    records = data["records"]
    models = {}
    for row in records:
        index = row["index"]
        actor = source["placements"][index]
        evidence = row["source"]
        if actor["actor_type"] != 0xE75C or actor["flags"] != 0 or actor["parent"] is not None:
            raise ValueError(f"{key} APOS{index} is outside the retained normal supply spec.")
        if (evidence["parameters"] != actor["parameters"] or evidence["matrix"] != actor["matrix"]
                or evidence["flags"] != actor["flags"]):
            raise ValueError(f"{key} APOS{index} has a different source record.")
        model = row["model_key"].removesuffix(".r2").replace("/", "-").lower()
        model_path = MODELS / model / f"{model}.glb"
        if not model_path.is_file():
            raise FileNotFoundError(model_path)
        models[model] = model_path.relative_to(PROJECT).as_posix()

    output = ROOT / f"supplies/{key}.tscn"
    output.parent.mkdir(exist_ok=True)
    lines = [
        "[gd_scene format=3]", "",
        '[ext_resource type="Script" path="res://scripts/pickups/supply_generators.gd" id="supply"]',
        '[ext_resource type="Script" path="res://scripts/pickups/equipment_pickup.gd" id="item"]',
    ]
    for model, path in models.items():
        lines.append(f'[ext_resource type="PackedScene" path="res://{path}" id="{model}"]')
    lines.extend([
        "", '[node name="SupplyGenerators" type="Node3D"]',
        'script = ExtResource("supply")', f'level_key = &"{key}"',
        f'source_sha256 = "{source["source"]["sha256"]}"',
    ])
    for prop in PROPERTY_NAMES:
        lines.append(f"{prop} = {data['constants'][prop]:.9g}")
    for row in records:
        index = row["index"]
        actor = source["placements"][index]
        model = row["model_key"].removesuffix(".r2").replace("/", "-").lower()
        identifier = actor["id"]
        node = f"Supply_{identifier}"
        position = ", ".join(format(value, ".9g") for value in actor["position"])
        lines.extend([
            "", f'[node name="{node}" type="Node3D" parent="."]',
            f'position = Vector3({position})', "visible = false",
            'script = ExtResource("item")', f'source_id = &"{identifier}"',
            'actor_type = 59228', f'pool_ordinal = {index}', f'pickup_id = {row["id"]}', 'native_flags = 0',
            "", f'[node name="Model" parent="{node}" instance=ExtResource("{model}")]',
        ])
    with output.open("x", encoding="utf-8") as stream:
        stream.write("\n".join([*lines, ""]))
    print(f"{key}: {len(records)} source supply machines")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("key")
    parser.add_argument("report", type=Path)
    args = parser.parse_args()
    export(args.key, args.report)
