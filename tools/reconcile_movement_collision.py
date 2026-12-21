#!/usr/bin/env python3
"""Apply the native player mask without replacing authored Godot collision edits."""

import json
import math
import re
from pathlib import Path

from upgrade_projectile_collision import BODY, LAYER, PROJECT, SHAPE_DATA, SHAPE_NODE, source_faces


PLAYER = 0x200
PROJECTILE = 0x400
SCENES = PROJECT / "scenes"


def supplement(points):
    resources = []
    bodies = []
    for number, (section, vertices) in enumerate(points.items()):
        shape = f"Body_{number}"
        coordinates = ", ".join(format(value, ".9g") for value in vertices)
        resources.extend((f'[sub_resource type="ConcavePolygonShape3D" id="{shape}"]',
                          f"data = PackedVector3Array({coordinates})", "backface_collision = true", ""))
        node = f"Movement_{section}"
        bodies.extend((f'[node name="{node}" type="StaticBody3D" parent="."]', "collision_mask = 0", "",
                       f'[node name="Shape" type="CollisionShape3D" parent="{node}"]',
                       f'shape = SubResource("{shape}")', ""))
    return "\n".join(['[gd_scene format=3]', "", *resources, '[node name="MovementSupplements" type="Node3D"]', "", *bodies])


def add_movement_materials(path):
    """Match attached face order before adding gameplay flags to an existing supplement."""
    source = PROJECT / "generated" / path.stem / "collision.json"
    sections = {row["id"]: row for row in json.loads(source.read_text(encoding="utf-8"))["sections"]
                if not row["dynamic"]}
    scene = path.read_text(encoding="utf-8")
    shapes = dict(SHAPE_DATA.findall(scene))
    pattern = re.compile(r'(?m)^\[node name="Movement_(static_\d+)" type="StaticBody3D" parent="\."\]\n'
                         r'([^\[]*)(\[node name="Shape" type="CollisionShape3D" parent="Movement_\1"\]\n'
                         r'shape = SubResource\("([^"]+)"\)\n)')
    updated = 0

    def update(match):
        nonlocal updated
        key, properties, shape_block, shape_id = match.groups()
        if "metadata/prototype_face_flags" in properties or key not in sections or shape_id not in shapes:
            return match[0]
        coordinates = tuple(map(float, shapes[shape_id].split(", ")))
        points, flags = source_faces(sections[key], PLAYER)
        for indices in (list(range(len(flags))), [i for i, mask in enumerate(flags) if not mask & PROJECTILE]):
            if 9 * len(indices) == len(coordinates) and all(
                    math.isclose(coordinates[9 * i + j], points[9 * index + j], rel_tol=3e-6, abs_tol=1e-4)
                    for i, index in enumerate(indices) for j in range(9)):
                packed = ", ".join(str(flags[i]) for i in indices)
                updated += 1
                head = match[0].split("\n", 1)[0]
                return f"{head}\n{properties.rstrip()}\nmetadata/prototype_face_flags = PackedInt32Array({packed})\n\n{shape_block}"
        return match[0]

    modified = pattern.sub(update, scene)
    if updated:
        pending = path.with_suffix(".tscn.tmp")
        pending.write_text(modified, encoding="utf-8")
        pending.replace(path)
    return updated


def reconcile(path):
    scene = path.read_text(encoding="utf-8")
    if 'id="17_movement_supplements"' in scene or 'res://scenes/static_collision/' in scene:
        return 0, 0, []
    source = PROJECT / "generated" / path.stem / "collision.json"
    sections = {s["id"]: s for s in json.loads(source.read_text(encoding="utf-8"))["sections"] if not s["dynamic"]}
    shape_by_node = dict(SHAPE_NODE.findall(scene))
    shapes = dict(SHAPE_DATA.findall(scene))
    new_geometry = {}
    seen = set()
    preserved = []
    moved = 0

    def update(match):
        nonlocal moved
        name, section_id, props = match.groups()
        seen.add(section_id)
        section = sections.get(section_id)
        shape = shapes.get(shape_by_node.get(name))
        if section is None or shape is None or "metadata/prototype_face_flags" not in props:
            preserved.append(name)
            return match[0]
        positions, projectile = source_faces(section, PROJECTILE)
        authored = shape.split(", ")
        if len(authored) != len(positions) or any(not math.isclose(float(a), b, rel_tol=3e-6, abs_tol=1e-4)
                                                 for a, b in zip(authored, positions)):
            preserved.append(name)
            return match[0]
        body = source_faces(section, PLAYER)
        shared = all(mask & PLAYER for mask in projectile)
        if not shared:
            old_layer = int(LAYER.search(props)[1])
            props = LAYER.sub(f"collision_layer = {old_layer & ~1}", props, count=1)
            moved += 1
        points = [point for index, mask in enumerate(body[1]) if not shared or not mask & PROJECTILE
                  for point in body[0][index * 9:index * 9 + 9]]
        if points:
            new_geometry[section_id] = points
        return match[0].split("\n", 1)[0] + "\n" + props

    modified = BODY.sub(update, scene)
    for section_id in sections.keys() - seen:
        points, flags = source_faces(sections[section_id], PLAYER)
        if points and not any(mask & PROJECTILE for mask in flags):
            new_geometry[section_id] = points

    if new_geometry:
        layer = SCENES / "movement_supplements" / path.name
        layer.parent.mkdir(exist_ok=True)
        block = re.search(r"\n\n\[sub_resource ", modified)
        if block is None or '[node name="Collision"' not in modified:
            raise ValueError(f"Unexpected authored scene structure in {path}")
        uri = layer.relative_to(PROJECT).as_posix()
        resource = f'[ext_resource type="PackedScene" path="res://{uri}" id="17_movement_supplements"]'
        instance = '[node name="MovementSupplements" parent="Collision" instance=ExtResource("17_movement_supplements")]'
        modified = modified[:block.start()] + "\n" + resource + modified[block.start():]
        editable = re.search(r"\n\[editable ", modified)
        at = editable.start() if editable else len(modified)
        modified = modified[:at].rstrip() + "\n\n" + instance + "\n" + modified[at:]
        if not layer.exists():
            layer.write_text(supplement(dict(sorted(new_geometry.items()))), encoding="utf-8")
    if modified != scene:
        temporary = path.with_suffix(".tscn.tmp")
        temporary.write_text(modified, encoding="utf-8")
        temporary.replace(path)
    return moved, sum(len(values) // 9 for values in new_geometry.values()), preserved


if __name__ == "__main__":
    for path in sorted((SCENES / "levels").glob("*.tscn")):
        moved, faces, preserve = reconcile(path)
        print(f"{path.stem}: {moved} projectile-only bodies, {faces} supplementary player faces")
        for body in preserve:
            print(f"  Preserved existing edit: {body}")
    for path in sorted((SCENES / "movement_supplements").glob("*.tscn")):
        print(f"{path.stem}: {add_movement_materials(path)} movement bodies updated with face materials")
