#!/usr/bin/env python3
"""Retain original PGMS corner addressing and descriptor bytes as Godot resources."""

import argparse
import hashlib
import json
from pathlib import Path
import struct
import sys


def signed(value):
    return value - (1 << 32) if value >= (1 << 31) else value


def write(key, digest, entries, output):
    rows = [
        f'[gd_resource type="Resource" script_class="PortVertexLightBank" '
        f'load_steps={len(entries) + 3} format=3]',
        '[ext_resource type="Script" path="res://scripts/environment/vertex_light_bank.gd" id="bank"]',
        '[ext_resource type="Script" path="res://scripts/environment/vertex_light_descriptor.gd" id="row"]',
    ]
    ids = []
    for index, (header, corners) in enumerate(entries):
        value, auxiliary, tag, _count = struct.unpack("<4I", header)
        name = f"Light_{index}"
        ids.append(f'SubResource("{name}")')
        values = ", ".join(str(signed(value)) for (value,) in struct.iter_unpack("<I", corners))
        rows.append(f'[sub_resource type="Resource" id="{name}"]\nscript = ExtResource("row")\n'
                    f'initial_byte = {value & 255}\nauxiliary_byte = {auxiliary & 255}\n'
                    f'source_word = {tag}\ncorner_entries = PackedInt32Array({values})')
    rows.append(f'[resource]\nscript = ExtResource("bank")\nlevel_key = &"{key}"\n'
                f'source_sha256 = "{digest}"\ndescriptors = Array[ExtResource("row")]([{", ".join(ids)}])')
    (output / f"{key}.tres").write_text("\n\n".join(rows) + "\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", required=True, type=Path)
    parser.add_argument("--game-dir", required=True, type=Path)
    parser.add_argument("--target-project", required=True, type=Path)
    args = parser.parse_args()
    source = args.source_project.resolve(strict=True)
    game = args.game_dir.resolve(strict=True)
    target = args.target_project.resolve(strict=True)
    if target.is_relative_to(source):
        parser.error("Output must be outside the source project.")

    sys.path.insert(0, str(source / "reversed-game/tools"))
    from ffdeep import read_ground_scene, read_pgms, validate_ground_scene
    from fftool import read_lpc

    files = {path.stem.casefold(): path for path in (game / "Levels").iterdir() if path.suffix.casefold() == ".lpc"}
    output = target / "scenes/light_descriptors"
    output.mkdir(parents=True, exist_ok=True)
    for path in sorted((target / "generated").glob("*/scene.json")):
        scene = json.loads(path.read_text(encoding="utf-8"))
        switches = [actor for actor in scene["placements"] if actor["actor_type"] == 0xD9FC]
        if not switches:
            continue
        key = path.parent.name
        raw = files[key].read_bytes()
        digest = hashlib.sha256(raw).hexdigest()
        if scene["source"]["sha256"] != digest:
            raise ValueError(f"Source revision mismatch at {key}")
        mesh = read_pgms(next(chunk for tag, _, chunk in read_lpc(raw) if tag == b"PGMS"))
        ground = read_ground_scene(mesh.tail)
        validate_ground_scene(mesh, ground)
        if any(actor["parameters"][0] not in range(len(ground.lights)) for actor in switches):
            raise ValueError(f"Invalid D9FC descriptor index on {key}")
        write(key, digest, ground.lights, output)
        print(f"{key}: {len(switches)} D9FC sources, {len(ground.lights)} descriptors, "
              f"{sum(len(corners) // 16 for _, corners in ground.lights)} original corner links")


if __name__ == "__main__":
    main()
