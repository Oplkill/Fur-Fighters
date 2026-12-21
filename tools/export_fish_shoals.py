#!/usr/bin/env python3
"""Bake editable D09C owners for exact retained APOS rows, without changing their maps."""

import argparse
import json
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[1]
SPECIES = ("fish", "fishmed", "fishbig")
LEVELS = ("newyk_l1", "dino_l2", "angkr_l1", "final_l3", "final_dm")
# The source rectangles sometimes extend across the adjoining floor.
ENCLOSURES = {
    ("newyk_l1", "apos_0457"): 22,
    ("newyk_l1", "apos_0459"): 197,
    ("newyk_l1", "apos_0460"): 19,
    ("dino_l2", "apos_0046"): 39,
    ("final_l3", "apos_0051"): 1,
}
SWIM_FLOORS = {
    ("newyk_l1", "apos_0457"): 9.31,
    ("newyk_l1", "apos_0459"): 9.05,
    ("newyk_l1", "apos_0460"): 0.42,
    ("final_dm", "apos_0049"): 48.9,
    ("final_dm", "apos_0050"): 47.2,
}
SWIM_CEILINGS = {("newyk_l1", "apos_0459"): 9.88}
# Glass outlines in newyk_l1 dynamic section 45 and pebbled tank floors in
# the arena. These tanks exist as geometry without water volumes.
AQUARIUMS = {
    ("newyk_l1", "apos_0454"): (-39.62, 1038.84, -88.70, 4.95, 15.74, 36.34),
    ("newyk_l1", "apos_0455"): (-7.56, 1038.84, -88.70, 4.94, 15.74, 47.24),
    ("final_dm", "apos_0046"): (-0.44, 52.0, -96.53, 29.70, 8.0, 11.66),
    ("final_dm", "apos_0047"): (0.33, 52.0, 54.51, 28.32, 8.0, 13.46),
}
# In both corner tanks the water and the glass have different local axes.
# Measure the glass in the shoal's axes to keep its diagonal wall intact.
LOCAL_AQUARIUMS = {
    ("newyk_l1", "apos_0456"): (-13.85, 0.207, -0.33, 13.48, 4.5, 26.57),
    ("newyk_l1", "apos_0458"): (-11.93, 0.337, 0.47, 11.70, 4.4, 27.27),
}


def bake(key, generated, scenes):
    data = json.loads((generated / key / "scene.json").read_text(encoding="utf-8"))
    if data["level_key"] != key:
        raise ValueError(f"Source scene key mismatch: {key}")
    actors = [row for row in data["placements"] if row["actor_type"] == 0xD09C]
    if not actors or any(row["parent"] is not None for row in actors):
        raise ValueError(f"Unsupported D09C attachment in {key}")
    target = scenes / f"{key}.tscn"
    if target.exists():
        raise FileExistsError(f"Preserve {target} before regenerating its editable owners.")
    for species in SPECIES:
        if not (generated / "models" / species / f"{species}.glb").is_file():
            raise FileNotFoundError(species)
    text = [
        "[gd_scene format=3]", "",
        '[ext_resource type="Script" path="res://scripts/environment/fish_shoals.gd" id="group"]',
        '[ext_resource type="Script" path="res://scripts/environment/fish_shoal.gd" id="shoal"]',
        *(f'[ext_resource type="PackedScene" path="res://generated/models/{name}/{name}.glb" id="{name}"]'
          for name in SPECIES),
        "", '[node name="FishShoals" type="Node3D"]', 'script = ExtResource("group")', "",
    ]
    palette = "Array[PackedScene]([" + ", ".join(f'ExtResource("{name}")' for name in SPECIES) + "])"
    population = 0
    for row in actors:
        flags = row["flags"]
        size = row["parameters"][0] + (0 if flags & 0x20 else (flags & 3) + ((flags >> 2) & 7))
        if size <= 0:
            raise ValueError(f"Empty authored shoal {key}/{row['id']}")
        population += size
        text.extend((
            f'[node name="Shoal_{row["id"]}" type="Node3D" parent="."]',
            'script = ExtResource("shoal")',
            f'source_id = &"{row["id"]}"',
            f'species = {palette}',
        ))
        enclosure = ENCLOSURES.get((key, row["id"]))
        if enclosure is not None:
            text.append(f'enclosure = NodePath("../../Water/Water_apos_{enclosure:04}")')
        floor = SWIM_FLOORS.get((key, row["id"]))
        if floor is not None:
            text.append(f"swim_floor = {floor}")
        ceiling = SWIM_CEILINGS.get((key, row["id"]))
        if ceiling is not None:
            text.append(f"swim_ceiling = {ceiling}")
        local_bounds = LOCAL_AQUARIUMS.get((key, row["id"]))
        bounds = local_bounds or AQUARIUMS.get((key, row["id"]))
        if bounds is not None:
            text.append(f"aquarium_bounds = AABB({', '.join(map(str, bounds))})")
            if local_bounds is not None:
                text.append("aquarium_bounds_local = true")
        text.append("")
    scenes.mkdir(parents=True, exist_ok=True)
    target.write_text("\n".join(text), encoding="utf-8")
    return len(actors), population


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("levels", nargs="+", choices=LEVELS)
    parser.add_argument("--generated", type=Path, default=PROJECT / "generated")
    parser.add_argument("--scenes", type=Path, default=PROJECT / "scenes/fish_shoals")
    args = parser.parse_args()
    for key in args.levels:
        owners, fish = bake(key, args.generated, args.scenes)
        print(f"{key}: {owners} authored shoals, {fish} fish")


if __name__ == "__main__":
    main()
