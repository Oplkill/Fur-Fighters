#!/usr/bin/env python3
"""Export D56A rigs and native Godot ray-query shapes without loading the source game."""

import argparse
import math
from pathlib import Path

from export_bad_place_cast import ASSETS, MAP, PROJECT, read_json, slug
from export_port_assets import TextureStore, load_readers, publish
from models import write_skeletons


def encode(values):
    return ", ".join(format(value, ".9g") for value in values)


def cast_shapes(collision):
    resources, nodes = [], []
    triangle_counts = [0, 0]
    for row in collision["sections"]:
        vertices = row["vertices"]
        source_pose = row["matrix"]
        pose = encode(source_pose[i] for i in (0, 1, 2, 4, 5, 6, 8, 9, 10, 12, 13, 14))
        for lane, (accepted, layer) in enumerate(((0x4000, 4096), (0xe700, 8192))):
            faces = []
            for first, second, third, flags in row["faces"]:
                if not flags & accepted or len({first, second, third}) < 3:
                    continue
                a, b, c = vertices[first], vertices[second], vertices[third]
                edge = [x - y for x, y in zip(b, a)]
                diagonal = [x - y for x, y in zip(c, a)]
                normal = [edge[i - 2] * diagonal[i - 1] - edge[i - 1] * diagonal[i - 2] for i in range(3)]
                if math.fsum(part * part for part in normal) > 1e-9:
                    faces.extend((*a, *b, *c))
            if not faces:
                continue
            name = f'{row["id"]}_{lane}'
            resources += [f'[sub_resource type="ConcavePolygonShape3D" id="{name}"]',
                          f'data = PackedVector3Array({encode(faces)})', 'backface_collision = true', '']
            node_type = "AnimatableBody3D" if row["dynamic"] else "StaticBody3D"
            nodes += [f'[node name="{name}" type="{node_type}" parent="."]',
                      f'transform = Transform3D({pose})',
                      f'collision_layer = {layer}', 'collision_mask = 0']
            if row["dynamic"]:
                nodes += ['sync_to_physics = false', f'metadata/geometry_section = &"{row["id"]}"']
            nodes += ['', f'[node name="Shape" type="CollisionShape3D" parent="{name}"]',
                      f'shape = SubResource("{name}")', '']
            triangle_counts[lane] += len(faces) // 9
    return '\n'.join(['[gd_scene format=3]', '', *resources,
                      '[node name="FlightQueries" type="Node3D"]', '', *nodes]), triangle_counts


def bake(source, game):
    target = PROJECT / "scenes/bad_place"
    output = target / "imps.tscn"
    queries = target / "flight_queries.tscn"
    if output.exists() or queries.exists():
        raise FileExistsError("Preserve the editable flight scenes before rebuilding.")
    retained = read_json(source / "lab/bad-place/scene/ambient-creatures.json")
    placements = read_json(ASSETS / MAP / "scene.json")
    collision = read_json(ASSETS / MAP / "collision.json")
    if retained["level_sha256"] != placements["source"]["sha256"] or collision["source_sha256"] != retained["level_sha256"]:
        raise ValueError("Flight geometry and placements use different level revisions.")
    for row in retained["records"]:
        authored = placements["placements"][row["index"]]
        if authored["actor_type"] != 0xd56a or authored["matrix"] != row["matrix"] or authored["parent"] != row["parent"]:
            raise ValueError(f'Unverified flight placement {row["index"]}.')
    model = slug(retained["model"])
    readers = load_readers(source)
    database = readers[1].read_tdb((game / "texdb.tdb").read_bytes())
    result = publish(ASSETS / "bad_place_imps", lambda work: write_skeletons(
        game, source, {retained["model"]}, {}, database, readers, TextureStore, work, texture_overrides={}))
    if result["skeletons"] != 1 or result["unresolved"]:
        raise ValueError("Bad Place imp must use its authored rig.")
    root = f"res://generated/bad_place_imps/{model}/{model}"
    nodes = ['[gd_scene format=3]', '',
             '[ext_resource type="Script" path="res://scripts/bad_place/imp.gd" id="flight"]',
             f'[ext_resource type="PackedScene" path="{root}.glb" id="model"]', '',
             '[node name="Imps" type="Node3D"]', '']
    for row in retained["records"]:
        name = f'apos_{row["index"]:04d}'
        nodes += [f'[node name="{name}" type="Marker3D" parent="."]', 'script = ExtResource("flight")',
                  f'model_data_path = "{root}.json"', '',
                  f'[node name="Model" parent="{name}" instance=ExtResource("model")]', '']
    shapes, counts = cast_shapes(collision)
    target.mkdir(parents=True, exist_ok=True)
    queries.write_text(shapes, encoding="utf-8")
    output.write_text('\n'.join(nodes), encoding="utf-8")
    print(f'{len(retained["records"])} authored imps, {counts[0]} goal faces, {counts[1]} contact faces')


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    parser.add_argument("game_directory", type=Path)
    args = parser.parse_args()
    bake(args.source_project.resolve(), args.game_directory.resolve())
