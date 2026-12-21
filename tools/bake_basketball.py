#!/usr/bin/env python3
"""Publish the Lower East Quack court and native 0x2000 ball surfaces."""

import json
from pathlib import Path

from upgrade_projectile_collision import PROJECT, source_faces


OUTPUT = PROJECT / "scenes/minigames/newyk_l2_basketball.tscn"
LEVEL = PROJECT / "generated/newyk_l2"


def write():
    scene = json.loads((LEVEL / "scene.json").read_text())
    collision = json.loads((LEVEL / "collision.json").read_text())
    if scene["source"]["sha256"] != collision["source_sha256"]:
        raise ValueError("Lower East receiver poses and ball collision differ in source revision")
    poses = {row["index"]: row for row in scene["placements"]}
    expected = {383: 0x06B7, 385: 0xE890, 386: 0xE890, 387: 0x295A, 441: 0xA52E, 442: 0xA52E}
    if any(poses[index]["actor_type"] != kind for index, kind in expected.items()):
        raise ValueError("Unexpected source court actors")
    shapes = {"Static": [], "Yaw": [], "Pitch": []}
    moving = {poses[index]["parameters"][0]: name for index, name in ((385, "Yaw"), (386, "Pitch"))}
    for section in collision["sections"]:
        target = moving.get(section["index"]) if section["dynamic"] else "Static"
        if target:
            points, _ = source_faces(section, 0x2000)
            shapes[target].extend(points)
    contents = [
        '[gd_scene format=3]', "",
        '[ext_resource type="Script" path="res://scripts/minigames/basketball.gd" id="1"]',
        '[ext_resource type="PackedScene" path="res://generated/models/balls-basketball/balls-basketball.glb" id="2"]', "",
        '[sub_resource type="SphereShape3D" id="Sphere"]', "radius = 0.5", "",
    ]
    for name, points in shapes.items():
        if points:
            coords = ", ".join(format(value, ".9g") for value in points)
            contents.extend([f'[sub_resource type="ConcavePolygonShape3D" id="{name}"]',
                             f"data = PackedVector3Array({coords})", "backface_collision = true", ""])
    contents.extend([
        '[node name="Basketball" type="Node3D"]', 'script = ExtResource("1")', "",
        '[node name="Ball" type="CharacterBody3D" parent="."]',
        "visible = false", "collision_layer = 0", "collision_mask = 1024", "",
        '[node name="Sphere" type="CollisionShape3D" parent="Ball"]', 'shape = SubResource("Sphere")', "",
        '[node name="Model" parent="Ball" instance=ExtResource("2")]',
        "transform = Transform3D(0.5, 0, 0, 0, 0.5, 0, 0, 0, 0.5, 0, 0, 0)", "",
    ])
    for name, points in shapes.items():
        if not points:
            continue
        node = name + "BallSurface"
        contents.extend([f'[node name="{node}" type="StaticBody3D" parent="."]',
                         "collision_layer = 1024", "collision_mask = 0", "",
                         f'[node name="Shape" type="CollisionShape3D" parent="{node}"]',
                         f'shape = SubResource("{name}")', ""])
    OUTPUT.write_text("\n".join(contents), encoding="utf-8")
    print(f"{sum(len(points) for points in shapes.values()) // 9} collision faces for the source ball query")


if __name__ == "__main__":
    if OUTPUT.exists():
        raise SystemExit(f"Preserve the existing editable scene {OUTPUT}")
    write()
