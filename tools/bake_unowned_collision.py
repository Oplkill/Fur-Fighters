#!/usr/bin/env python3
"""Bake collision of PGMS dynamic records that the source treats as static."""

import argparse
import json
import re

from upgrade_projectile_collision import PROJECT, source_faces


SCENES = PROJECT / "scenes"
ARENA_OWNERS = {0xB679, 0x9A41, 0xBFFA, 0xB814, 0x88E1, 0xE4CC, 0x0B4F}
CAMPAIGN_OWNER_ADDITIONS = {"newyk_l1": [(816, 0x18D9)]}


def bake_static(records):
    resources = []
    bodies = []
    total = 0
    for source in records:
        points, masks = source_faces(source, 0xF700)
        layers = {}
        for index, flags in enumerate(masks):
            layer = int(bool(flags & 0x200)) | 2 * bool(flags & 0x100) | 8 * bool(flags & 0x400)
            if flags & 0x1000:
                layer |= 32
            if flags & 0xE700 and not flags & 0x500:
                layer |= 64
            if layer:
                coordinates, metadata = layers.setdefault(layer, ([], []))
                coordinates.extend(points[index * 9:index * 9 + 9])
                metadata.append(flags)
        for layer, (coordinates, metadata) in layers.items():
            total += len(metadata)
            key = f'{source["id"]}_{layer}'
            vertices = ", ".join(format(value, ".9g") for value in coordinates)
            values = ", ".join(map(str, metadata))
            resources.extend((f'[sub_resource type="ConcavePolygonShape3D" id="{key}"]',
                              f"data = PackedVector3Array({vertices})", "backface_collision = true", ""))
            body = "Unowned_" + key
            bodies.extend((f'[node name="{body}" type="StaticBody3D" parent="."]',
                           f"collision_layer = {layer}", "collision_mask = 0",
                           f"metadata/prototype_face_flags = PackedInt32Array({values})", "",
                           f'[node name="Shape" type="CollisionShape3D" parent="{body}"]',
                           f'shape = SubResource("{key}")', ""))
    return total, "\n".join(['[gd_scene format=3]', "", *resources, '[node name="UnownedCollision" type="Node3D"]', "", *bodies])


def bake(level, plans, arena):
    key = level.stem
    base = PROJECT / "generated" / key
    actors = json.loads((base / "scene.json").read_text())["placements"]
    if arena:
        owners = [actor for actor in actors if actor["actor_type"] in ARENA_OWNERS]
    else:
        owners = []
        for index, type_id in dict(plans[key] + CAMPAIGN_OWNER_ADDITIONS.get(key, [])).items():
            if actors[index]["actor_type"] != type_id:
                raise ValueError(f"Unsupported actor plan revision in {key}, index {index}")
            owners.append(actors[index])
    bindings = [actor["parameters"][0] for actor in owners]
    if len(bindings) != len(set(bindings)):
        raise ValueError(f"More than one source owner in {key}")
    sections = json.loads((base / "collision.json").read_text())["sections"]
    candidates = [record for record in sections if record["dynamic"] and record["index"] not in bindings]
    count, baked = bake_static(candidates)
    if not count:
        return 0
    path = SCENES / "unowned_collision" / level.name
    if not path.exists():
        path.parent.mkdir(exist_ok=True)
        path.write_text(baked, encoding="utf-8")
    text = level.read_text(encoding="utf-8")
    resource_id = "19_unowned_colliders"
    if f'id="{resource_id}"' in text:
        return count
    resource = (f'[ext_resource type="PackedScene" path="res://{path.relative_to(PROJECT).as_posix()}"'
                f' id="{resource_id}"]')
    instance = f'[node name="UnownedCollision" parent="Collision" instance=ExtResource("{resource_id}")]'
    position = text.index("\n\n[sub_resource ")
    text = text[:position] + "\n" + resource + text[position:]
    editable = re.search(r"\n\[editable ", text)
    end = editable.start() if editable else len(text)
    modified = text[:end].rstrip() + "\n\n" + instance + "\n" + text[end:]
    pending = level.with_suffix(".tscn.tmp")
    pending.write_text(modified, encoding="utf-8")
    pending.replace(level)
    return count


def bake_pipe_surfaces(key):
    directory = PROJECT / "generated" / key
    scene = json.loads((directory / "scene.json").read_text(encoding="utf-8"))
    collision = json.loads((directory / "collision.json").read_text(encoding="utf-8"))
    if scene["source"]["sha256"] != collision["source_sha256"]:
        raise ValueError(f"Collision and placements differ for {key}")
    pipes = {actor["parameters"][0] for actor in scene["placements"] if actor["actor_type"] == 0x7DD7}
    sections = [record for record in collision["sections"] if record["dynamic"] and record["index"] in pipes]
    if not pipes or pipes != {record["index"] for record in sections}:
        raise ValueError(f"Missing authored pipe geometry for {key}")
    count, contents = bake_static(sections)
    path = SCENES / "pipe_surfaces" / f"{key}.tscn"
    path.parent.mkdir(exist_ok=True)
    with path.open("x", encoding="utf-8") as stream:
        stream.write(contents.replace('[node name="UnownedCollision"', '[node name="PipeSurfaces"', 1))
    return count


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    scope = parser.add_mutually_exclusive_group(required=True)
    scope.add_argument("owner_plan", nargs="?", type=str)
    scope.add_argument("--pipe-surfaces", choices=("dam_l3",))
    args = parser.parse_args()
    if args.pipe_surfaces:
        print(f"{args.pipe_surfaces}: {bake_pipe_surfaces(args.pipe_surfaces)} source pipe faces")
        raise SystemExit(0)
    from pathlib import Path
    source = Path(args.owner_plan).read_text(encoding="utf-8")
    owner_table = source.split("inline std::vector<PushPlan>", maxsplit=1)[0]
    plans = {key: [(int(index), int(kind, 16)) for index, kind in re.findall(r"\{(\d+),0[xX]([0-9a-fA-F]+),[0-3]\}", row)]
             for key, row in re.findall(r'if\(key=="([a-z0-9_]+)"\)return (.*?);', owner_table)}
    for directory in ("levels", "arenas"):
        for scene in sorted((SCENES / directory).glob("*.tscn")):
            count = bake(scene, plans, directory == "arenas")
            if count:
                print(f"{scene.stem}: {count} source faces retained in world space")
