#!/usr/bin/env python3
"""Convert retained vehicle-query sections to editable Godot physics bodies."""

import argparse
import json
from pathlib import Path
import struct

from upgrade_projectile_collision import PROJECT, source_faces


def exact(stream, size):
    result = stream.read(size)
    if len(result) != size:
        raise ValueError("Truncated vehicle collision data")
    return result


def bake(cache, key):
    source = json.loads((PROJECT / f"generated/{key}/scene.json").read_text(encoding="utf-8"))
    shapes = []
    bodies = []
    face_count = 0
    with cache.open("rb") as stream:
        if exact(stream, 8) != b"FFVABBG1" or exact(stream, 64).decode() != source["source"]["sha256"]:
            raise ValueError("Vehicle query file is for a different level revision")
        for index in range(struct.unpack("<I", exact(stream, 4))[0]):
            owner, dynamic, *matrix = struct.unpack("<iI16f", exact(stream, 72))
            arrays = [exact(stream, stride * struct.unpack("<I", exact(stream, 4))[0])
                      for stride in (20, 8, 16, 20, 8)]
            vertices = [row[:3] for row in struct.iter_unpack("<3f8s", arrays[0])]
            faces = [(*row[:3], row[8]) for row in struct.iter_unpack("<8HI", arrays[3])]
            points, flags = source_faces({"matrix": matrix, "vertices": vertices, "faces": faces}, 0x20200)
            if not flags:
                continue
            face_count += len(flags)
            body = f"VehicleSection_{index:04d}"
            shapes.extend((f'[sub_resource type="ConcavePolygonShape3D" id="{body}"]',
                           "data = PackedVector3Array(" + ", ".join(format(value, ".9g") for value in points) + ")",
                           "backface_collision = true", ""))
            bodies.extend((f'[node name="{body}" type="AnimatableBody3D" parent="."]' if dynamic else
                           f'[node name="{body}" type="StaticBody3D" parent="."]',
                           "collision_layer = 2048", "collision_mask = 0"))
            if dynamic:
                bodies.append("sync_to_physics = false")
            if owner >= 0:
                bodies.append(f'metadata/placement = &"apos_{owner:04d}"')
            bodies.extend(("metadata/prototype_face_flags = PackedInt32Array(" + ", ".join(map(str, flags)) + ")", "",
                           f'[node name="Shape" type="CollisionShape3D" parent="{body}"]',
                           f'shape = SubResource("{body}")', ""))
        if stream.read(1):
            raise ValueError("Trailing vehicle collision data")
    return "\n".join(["[gd_scene format=3]", "", *shapes, '[node name="VehicleQueries" type="Node3D"]', "", *bodies]), face_count


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("key")
    parser.add_argument("cache", type=Path)
    args = parser.parse_args()
    if not args.key.isidentifier():
        parser.error("Provide a level identifier")
    scene, count = bake(args.cache, args.key)
    path = PROJECT / f"scenes/vehicle_queries/{args.key}.tscn"
    path.parent.mkdir(exist_ok=True)
    with path.open("x", encoding="utf-8") as output:
        output.write(scene)
    print(f"{args.key}: {count} original vehicle-query faces")
