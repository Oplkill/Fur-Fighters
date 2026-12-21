#!/usr/bin/env python3
"""Resolve F4B4 descriptors to imported Ogg resources on editable campaign scenes."""

import argparse
import json
from pathlib import Path
import struct

from export_port_assets import load_readers
from media import table_string


PROJECT = Path(__file__).resolve().parents[2]
ASSETS = PROJECT / "generated"
SCENES = PROJECT / "scenes"


def bake(source, game):
    load_readers(source)
    from ffplayer_animation import executable_reader

    read = executable_reader((game / "furfighters.exe").read_bytes())
    music = json.loads((ASSETS / "audio/manifest.json").read_text(encoding="utf-8"))["music"]
    outputs = {Path(row["source_file"]).name.casefold(): row["path"] for row in music}
    planned = []
    for path in sorted((SCENES / "levels").glob("*.tscn")):
        data = ASSETS / path.stem / "scene.json"
        if not data.is_file():
            continue
        actors = json.loads(data.read_text(encoding="utf-8"))["placements"]
        references = {}
        for actor in actors:
            if actor["actor_type"] != 0xf4b4:
                continue
            if actor["flags"] & ~15:
                raise ValueError(f'{path.stem}/{actor["id"]} has unsupported stream flags.')
            descriptor = actor["parameters"][1]
            slot, = struct.unpack("<I", read(0x5A0144 + descriptor * 4, 4))
            pointer, = struct.unpack("<I", read(0x5B4958 + slot * 4, 4))
            filename = table_string(read, pointer).replace("\\", "/").split("/")[-1]
            track = outputs.get(filename.casefold())
            if track is None or not (ASSETS / "audio" / track).is_file():
                raise ValueError(f'{path.stem}/{actor["id"]} has no imported {filename} track.')
            references[actor["id"]] = track
        if references:
            planned.append((path, references))
    for level, references in planned:
        write_zone_scene(level, references)
    print(f"{sum(len(rows) for _, rows in planned)} source stream placements across {len(planned)} campaign scenes")


def write_zone_scene(level, references):
    zone_path = SCENES / "ambience" / level.name
    if not zone_path.exists():
        zone_path.parent.mkdir(parents=True, exist_ok=True)
        tracks = {track: f"track_{i}" for i, track in enumerate(sorted(set(references.values())))}
        lines = ['[gd_scene format=3]', '',
                 '[ext_resource type="Script" path="res://scripts/machinery/level_ambience.gd" id="zones"]']
        for track, resource in tracks.items():
            lines.append(f'[ext_resource type="AudioStream" path="res://generated/audio/{track}" id="{resource}"]')
        lines.extend(['', '[node name="Ambience" type="Node3D"]', 'script = ExtResource("zones")'])
        slots = [f'&"{owner}": ExtResource("{tracks[track]}")' for owner, track in references.items()]
        lines.extend(['streams = Dictionary[StringName, AudioStreamOggVorbis]({' + ', '.join(slots) + '})', ''])
        zone_path.write_text('\n'.join(lines), encoding="utf-8")
    current = level.read_text(encoding="utf-8")
    if '[node name="Ambience" ' in current:
        return
    header_end = current.index('\n')
    reference = zone_path.relative_to(PROJECT).as_posix()
    resource = f'\n\n[ext_resource type="PackedScene" path="res://{reference}" id="source_ambience"]'
    node = '\n\n[node name="Ambience" parent="." instance=ExtResource("source_ambience")]\n'
    temporary = level.with_suffix(".tscn.tmp")
    temporary.write_text((current[:header_end] + resource + current[header_end:]).rstrip() + node, encoding="utf-8")
    temporary.replace(level)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    parser.add_argument("game_directory", type=Path)
    args = parser.parse_args()
    bake(args.source_project.resolve(), args.game_directory.resolve())
