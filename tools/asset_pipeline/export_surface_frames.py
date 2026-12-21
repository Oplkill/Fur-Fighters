#!/usr/bin/env python3
"""Export authored nonzero-period PGMS texture frames as native Godot resources."""

import argparse
import hashlib
import json
from pathlib import Path
import struct

from export_port_assets import PROJECT, load_readers, source_texture_name
from models import resolve_asset
from textures import decode_embedded_texture


def convert(key, output, game, readers, external):
    ffdeep, fftool, _, materials = readers
    folder = output / key
    source = json.loads((folder / "scene.json").read_text(encoding="utf-8"))
    ground = json.loads((folder / "level.gltf").read_text(encoding="utf-8"))
    visible = {record["uri"] for record in ground["images"]}
    raw = resolve_asset(game / "Levels", f"{key}.lpc").read_bytes()
    if hashlib.sha256(raw).hexdigest() != source["source"]["sha256"]:
        raise ValueError(f"Scene source changed for {key}")
    mesh = ffdeep.read_pgms(next(payload for tag, _, payload in fftool.read_lpc(raw) if tag == b"PGMS"))
    assets = {}

    def texture(index, write=False):
        header, inline = mesh.textures[index]
        payload = external.get(source_texture_name(header), inline)
        key_hash = hashlib.sha256(header[36:44] + payload).hexdigest()[:24]
        path = f"textures/{key_hash}.png"
        if write and not (folder / path).is_file():
            image = decode_embedded_texture(header, payload, materials.decode_texture)
            image.save(folder / path)
        return path

    tracks = []
    skipped = []
    without_material = []
    for header, descriptors in mesh.animated_textures:
        period, slot, count = struct.unpack("<3I", header)
        frames = list(struct.unpack(f"<{count}I", descriptors))
        if not period or not frames:
            skipped.append({"slot": slot, "period": period, "frames": frames})
            continue
        try:
            target = texture(slot, True)
            paths = [texture(frame, True) for frame in frames]
        except (IndexError, ValueError) as error:
            skipped.append({"slot": slot, "period": period, "frames": frames, "reason": str(error)})
            continue
        if target not in visible:
            without_material.append(slot)
        for path in [target, *paths]:
            if path not in assets:
                assets[path] = f"texture_{len(assets):04d}"
        tracks.append((slot, period, assets[target], [assets[path] for path in paths]))

    if tracks:
        relative = folder.relative_to(PROJECT).as_posix()
        types = "res://scripts/materials/"
        lines = ['[gd_resource type="Resource" format=3]', '',
                 f'[ext_resource type="Script" path="{types}surface_frame_set.gd" id="set"]',
                 f'[ext_resource type="Script" path="{types}surface_frame_track.gd" id="track"]']
        for filename, uid in assets.items():
            lines.append(f'[ext_resource type="Texture2D" path="res://{relative}/{filename}" id="{uid}"]')
        references = []
        for slot, period, target, frames in tracks:
            identifier = f"pgms_{slot:04d}"
            references.append(f'SubResource("{identifier}")')
            images = ", ".join(f'ExtResource("{asset}")' for asset in frames)
            lines.extend(['', f'[sub_resource type="Resource" id="{identifier}"]', 'script = ExtResource("track")',
                          f"source_slot = {slot}", f"period_ticks = {period}", f'target = ExtResource("{target}")',
                          f"frames = Array[Texture2D]([{images}])"])
        lines.extend(['', '[resource]', 'script = ExtResource("set")',
                      f'tracks = Array[ExtResource("track")]([{", ".join(references)}])', ''])
        path = folder / "surface_frames.tres"
        pending = path.with_suffix(".tmp")
        pending.write_text("\n".join(lines), encoding="utf-8")
        pending.replace(path)
    return {"key": key, "automatic": len(tracks), "without_scene_material": without_material, "unconverted": skipped}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    parser.add_argument("game_dir", type=Path)
    parser.add_argument("--level", action="append")
    args = parser.parse_args()
    readers = load_readers(args.source_project)
    database = readers[1].read_tdb((args.game_dir / "texdb.tdb").read_bytes())
    external = {source_texture_name(h): payload for h, payload in database.textures}
    output = PROJECT / "generated"
    keys = args.level or [file.parent.name for file in sorted(output.glob("*/level.gltf"))]
    for key in keys:
        print(json.dumps(convert(key, output, args.game_dir, readers, external), ensure_ascii=False))


if __name__ == "__main__":
    main()
