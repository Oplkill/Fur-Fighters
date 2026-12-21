#!/usr/bin/env python3
"""Attach projectile metadata to untouched source-derived faces in existing Godot levels."""

import json
import math
import re
from pathlib import Path


PROJECT = Path(__file__).resolve().parents[1]
BODY = re.compile(r'(?m)^\[node name="(Body_(static_\d+))" type="StaticBody3D" parent="Collision"[^\n]*\]\n([^\[]*)')
SHAPE_NODE = re.compile(r'(?m)^\[node name="Shape" type="CollisionShape3D" parent="Collision/(Body_static_\d+)"[^\n]*\]\nshape = SubResource\("([^"]+)"\)\n')
SHAPE_DATA = re.compile(r'(?m)^\[sub_resource type="ConcavePolygonShape3D" id="([^"]+)"\]\ndata = PackedVector3Array\(([^\n]+)\)\n')
LAYER = re.compile(r'(?m)^collision_layer = (\d+)$')


def source_faces(section, accepted=0x400):
    matrix = section["matrix"]
    vertices = [tuple(matrix[axis] * x + matrix[axis + 4] * y + matrix[axis + 8] * z + matrix[axis + 12]
                      for axis in range(3)) for x, y, z in section["vertices"]]
    coordinates = []
    flags = []
    for first, second, third, mask, *_ in section["faces"]:
        if not mask & accepted:
            continue
        a, b, c = vertices[first], vertices[second], vertices[third]
        u = [b[index] - a[index] for index in range(3)]
        v = [c[index] - a[index] for index in range(3)]
        normal = [u[index - 2] * v[index - 1] - u[index - 1] * v[index - 2] for index in range(3)]
        if sum(component * component for component in normal) < 1e-9:
            continue
        coordinates.extend((*a, *b, *c))
        flags.append(mask)
    return coordinates, flags


def migrate(scene):
    original = scene.read_text(encoding="utf-8")
    source = PROJECT / "generated" / scene.stem / "collision.json"
    data = json.loads(source.read_text(encoding="utf-8"))
    if data["level_key"] != scene.stem:
        raise ValueError(f"Wrong collision source for {scene}")
    sections = {section["id"]: section for section in data["sections"] if not section["dynamic"]}
    shape_by_node = dict(SHAPE_NODE.findall(original))
    shapes = dict(SHAPE_DATA.findall(original))
    updated, skipped = 0, []

    def replace(match):
        nonlocal updated
        name, section_id, properties = match.groups()
        if "metadata/prototype_face_flags" in properties:
            return match[0]
        source_section = sections.get(section_id)
        shape_data = shapes.get(shape_by_node.get(name))
        if source_section is None or shape_data is None:
            skipped.append(name)
            return match[0]
        points, flags = source_faces(source_section)
        saved = shape_data.split(", ")
        if len(saved) != len(points) or any(not math.isclose(float(a), b, rel_tol=3e-6, abs_tol=1e-4)
                                           for a, b in zip(saved, points)):
            skipped.append(name)
            return match[0]
        layer = LAYER.search(properties)
        if layer:
            properties = LAYER.sub(f"collision_layer = {int(layer[1]) | 8}", properties, count=1)
        else:
            properties = "collision_layer = 9\n" + properties
        metadata = ", ".join(map(str, flags))
        first_line = match[0].split("\n", 1)[0]
        updated += 1
        return f"{first_line}\n{properties.rstrip()}\nmetadata/prototype_face_flags = PackedInt32Array({metadata})\n\n"

    result = BODY.sub(replace, original)
    if result != original:
        temporary = scene.with_suffix(".tscn.tmp")
        temporary.write_text(result, encoding="utf-8")
        temporary.replace(scene)
    return updated, skipped


if __name__ == "__main__":
    for scene in sorted((PROJECT / "scenes/levels").glob("*.tscn")):
        updated, skipped = migrate(scene)
        print(f"{scene.stem}: {updated} upgraded, {len(skipped)} preserved due to differing geometry")
        if skipped:
            print("  " + ", ".join(skipped))
