#!/usr/bin/env python3
"""Extract the Beaver Dam's four parented water areas and its two currents."""

import argparse
import hashlib
import json
from pathlib import Path
import sys

PROJECT = Path(__file__).resolve().parents[1]
LEVEL_KEY = "dam_l3"


def transform(matrix):
    # APOS stores basis columns. A text resource serializes basis rows.
    return "Transform3D(" + ", ".join(format(matrix[i], ".9g") for i in (
        0, 4, 8, 1, 5, 9, 2, 6, 10, 12, 13, 14)) + ")"


def scalars(values):
    return ", ".join(format(value, ".9g") for value in values)


def export(source):
    sys.path[:0] = [str(source / "reversed-game/tools"), str(source / "prototype")]
    from ffbinding import placement_depths, runtime_placement
    from ffdeep import read_apos, read_pgms
    from fftool import read_lpc, read_tdb
    from ffwater import actor_spec
    from native_materials import decode_texture

    generated = PROJECT / "generated"
    native = PROJECT / "scenes/beaver_dam/hydraulics.tscn"
    game = source / "orig_game/Fur Fighters"
    exported = json.loads((generated / LEVEL_KEY / "scene.json").read_text(encoding="utf-8"))
    raw = (game / exported["source"]["path"]).read_bytes()
    if hashlib.sha256(raw).hexdigest() != exported["source"]["sha256"]:
        raise ValueError("Beaver Dam water source revision differs from exported APOS.")
    if native.exists():
        raise FileExistsError("Preserve the editable hydraulics scene before a new extraction.")
    chunks = {tag: (data, count) for tag, count, data in read_lpc(raw)}
    placements = read_apos(*chunks[b"APOS"])
    depths = placement_depths(placements)
    waters = [row for row in placements if row["actor_type"] == 0x8B1F and row["parent"] is not None]
    if [row["index"] for row in waters] != [21, 22, 132, 158]:
        raise ValueError("Unexpected Beaver Dam parented water layout.")
    def name_of(header):
        return header[4:36].split(b"\0", 1)[0].decode("cp1252").casefold()

    texture_bank = read_tdb((game / "texdb.tdb").read_bytes())
    textures = {name_of(header): pixels for header, pixels in texture_bank.textures}
    local = read_pgms(chunks[b"PGMS"][0])
    resources = [
        '[ext_resource type="Script" path="res://scripts/water_area.gd" id="water"]',
        '[ext_resource type="Script" path="res://scripts/current_volume.gd" id="current"]',
        '[ext_resource type="Shader" path="res://scripts/water_surface.gdshader" id="surface_shader"]',
    ]
    shapes = []
    nodes = ['[node name="Hydraulics" type="Node3D"]', ""]
    for row in waters:
        index = row["index"]
        actor = exported["placements"][index]
        spec = actor_spec(runtime_placement(row, depths[index]), index + 1)
        identifier = actor["id"]
        width, depth = spec["dimensions"][:2]
        nodes.extend([
            f'[node name="Water_{identifier}" type="Node3D" parent="."]',
            f'transform = {transform(spec["matrix"])}', 'script = ExtResource("water")',
            f'source_id = &"{identifier}"', f"footprint = Vector2({scalars((width, depth))})",
            f'water_tag = {spec["tag"]}', "",
        ])
        if actor["flags"] & 0x200:
            continue
        image = generated / "water" / LEVEL_KEY / f"{identifier}.png"
        image.parent.mkdir(parents=True, exist_ok=True)
        header, pixels = local.textures[spec["texture"]]
        if not image.exists():
            decode_texture(header, textures.get(name_of(header), pixels)).save(image)
        resources.append(
            f'[ext_resource type="Texture2D" path="res://{image.relative_to(PROJECT).as_posix()}" id="{identifier}_texture"]')
        opacity = (0x70 if actor["flags"] & 0x100 else 0xff if actor["flags"] & 0x80 else 0xc0) / 255
        shapes.extend([
            f'[sub_resource type="ShaderMaterial" id="{identifier}_material"]',
            'shader = ExtResource("surface_shader")',
            f'shader_parameter/surface_texture = ExtResource("{identifier}_texture")',
            f'shader_parameter/surface_opacity = {opacity:.9g}', "",
            f'[sub_resource type="PlaneMesh" id="{identifier}_plane"]',
            f'material = SubResource("{identifier}_material")', f"size = Vector2({scalars((width, depth))})",
            f"center_offset = Vector3({scalars((width * 0.5, 0, depth * 0.5))})", "",
        ])
        nodes.extend([
            f'[node name="Surface" type="MeshInstance3D" parent="Water_{identifier}"]',
            f'mesh = SubResource("{identifier}_plane")', "",
        ])
    for actor in exported["placements"]:
        if actor["actor_type"] != 0x8A97:
            continue
        identifier = actor["id"]
        parameters = actor["parameters"]
        nodes.extend([
            f'[node name="Current_{identifier}" type="Node3D" parent="."]',
            f'transform = {transform(actor["matrix"])}', 'script = ExtResource("current")',
            f'source_id = &"{identifier}"',
            f"footprint = Vector3({scalars(value / 128 for value in parameters[:3])})",
            f"strength = {parameters[3] / 128 * 0.06:.9g}", "",
        ])
    native.write_text("\n".join(['[gd_scene format=3]', "", *resources, "", *shapes, *nodes]), encoding="utf-8")
    print(f"{native.name}: 4 parented water areas, 2 currents, 1 native surface texture")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    export(parser.parse_args().source_project)
