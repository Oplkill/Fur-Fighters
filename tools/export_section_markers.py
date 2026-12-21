#!/usr/bin/env python3
"""Restore vehicle-query faces which the earlier source cache excluded statically."""

import json
from pathlib import Path
import re

from upgrade_projectile_collision import PROJECT, source_faces


LAYER = 2048
MASK = 0x20200
BINDING = re.compile(r'placement_id = &"(apos_\d+)"\ngeometry_section = NodePath\("(dynamic_\d+)"\)')


def write(key, scene, collision, output):
    bindings = {}
    root = PROJECT / "scenes"
    for folder in ("machinery", "shared_machinery", "contact_machinery"):
        path = root / folder / f"{key}.tscn"
        if path.is_file():
            bindings.update(BINDING.findall(path.read_text(encoding="utf-8")))
    parents = {row["parent_key"] for row in scene["placements"] if row["actor_type"] == 0x83A3}
    assert parents and all(parent in bindings for parent in parents)
    polygons = {row["id"]: row for row in collision["sections"] if row["dynamic"]}
    shapes = []
    nodes = ['[node name="SourceMarkerQueries" type="Node3D"]']
    for parent in sorted(parents):
        section = polygons[bindings[parent]]
        points, flags = source_faces({**section, "matrix": [1, 0, 0, 0, 0, 1, 0, 0,
                                                             0, 0, 1, 0, 0, 0, 0, 1]}, MASK)
        if not flags:
            continue
        vertex_data = ", ".join(format(value, ".9g") for value in points)
        material_data = ", ".join(map(str, flags))
        shapes.append(f'[sub_resource type="ConcavePolygonShape3D" id="{parent}"]\n'
                      f'data = PackedVector3Array({vertex_data})\nbackface_collision = true')
        nodes.append(f'[node name="{parent}" type="AnimatableBody3D" parent="."]\n'
                     f'collision_layer = {LAYER}\ncollision_mask = 0\nsync_to_physics = false\n'
                     f'metadata/placement = &"{parent}"\n'
                     f'metadata/prototype_face_flags = PackedInt32Array({material_data})')
        nodes.append(f'[node name="Shape" type="CollisionShape3D" parent="{parent}"]\n'
                     f'shape = SubResource("{parent}")')
    content = [f'[gd_scene load_steps={len(shapes) + 1} format=3]', *shapes, *nodes]
    (output / f"{key}.tscn").write_text("\n\n".join(content) + "\n", encoding="utf-8")
    print(f"{key}: {len(parents)} first-bound marker parents, {len(shapes)} vehicle-query bodies")


def main():
    output = PROJECT / "scenes/vehicle_query_markers"
    output.mkdir(exist_ok=True)
    for path in sorted((PROJECT / "generated").glob("*/scene.json")):
        scene = json.loads(path.read_text(encoding="utf-8"))
        if not any(row["actor_type"] == 0x83A3 for row in scene["placements"]):
            continue
        collision = json.loads(path.with_name("collision.json").read_text(encoding="utf-8"))
        if collision["source_sha256"] != scene["source"]["sha256"]:
            raise ValueError(f"Source revision mismatch at {path.parent}")
        write(path.parent.name, scene, collision, output)


if __name__ == "__main__":
    main()
