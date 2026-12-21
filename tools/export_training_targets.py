#!/usr/bin/env python3
"""Publish the HomeW_L1 3BE8/A52E/966A range, rope texture and SRF bindings."""

import argparse
import hashlib
from pathlib import Path
import struct
import sys

from export_pickups import read_json, write_json

PROJECT = Path(__file__).resolve().parents[1]


def export(source, game, generated):
    sys.path[:0] = [str(source / "prototype"), str(source / "reversed-game/tools")]
    from ffdeep import read_pgms
    from ffplayer_animation import executable_reader
    from fftool import read_lpc, read_tdb
    from native_materials import decode_texture

    level = read_json(generated / "homew_l1/scene.json")
    raw = (game / "Levels/homew_l1.lpc").read_bytes()
    digest = hashlib.sha256(raw).hexdigest()
    if level["source"]["sha256"] != digest:
        raise ValueError("HomeW_L1 range source revision changed")
    by_index = {row["index"]: row for row in level["placements"]}
    bags = [row for row in by_index.values() if row["actor_type"] == 0x3BE8]
    rope_rows = [row for row in by_index.values()
                 if row["actor_type"] == 0x966A and row["parameters"][0] in {bag["index"] for bag in bags}]
    parents = {bag["parent"] for bag in bags}
    if len(bags) != 6 or len(rope_rows) != 6 or len(parents) != 1:
        raise ValueError("HomeW_L1 source range structure changed")
    counter = by_index[next(iter(parents))]
    if counter["actor_type"] != 0xA52E or by_index[counter["parent"]]["actor_type"] != 0xB679:
        raise ValueError("Training burst counter has an unexpected recipient")

    output = generated / "combat/training"
    output.mkdir(parents=True, exist_ok=True)
    mesh = read_pgms(next(chunk for tag, _, chunk in read_lpc(raw) if tag == b"PGMS"))
    texture_database = read_tdb((game / "texdb.tdb").read_bytes())
    textures = {header[4:36].split(b"\0")[0].lower(): pixels for header, pixels in texture_database.textures}
    root = "res://generated/"
    ropes = []
    copied = {}
    for row in rope_rows:
        bag, width, index, tint = row["parameters"]
        if index not in copied:
            header, data = mesh.textures[index]
            name = header[4:36].split(b"\0")[0].lower()
            path = output / f"rope_{index:03d}.png"
            decode_texture(header, textures.get(name, data)).save(path)
            copied[index] = root + path.relative_to(generated).as_posix()
        ropes.append({
            "source_id": row["id"],
            "bag_id": by_index[bag]["id"],
            "top_id": row["parent_key"],
            "top": by_index[row["parent"]]["position"],
            "width": width / 128,
            "texture": copied[index],
            "tint": [tint & 255, tint >> 8 & 255, tint >> 16 & 255],
        })

    samples = {row["index"]: root + "audio/" + row["path"]
               for row in read_json(generated / "audio/manifest.json")["banks"]["homew_l1"]["samples"]}
    read = executable_reader((game / "furfighters.exe").read_bytes())
    sounds = {}
    for address in (0x5A0344, 0x5A0348):
        handle = struct.unpack("<I", read(address, 4))[0]
        if handle >> 16 != 3:
            raise ValueError("Expected HomeW_L1 target sound bank")
        sounds[handle & 65535] = samples[handle & 65535]
    model = next(row["file"] for row in read_json(generated / "models/manifest.json")["models"]
                 if row["source_path"].casefold() == "models/flourbag.pml")
    write_json(output / "homew_l1.json", {
        "format": "prototype.training_targets.v1",
        "key": "homew_l1",
        "sha256": digest,
        "model": root + "models/" + model,
        "counter": {
            "source_id": counter["id"], "parent_id": counter["parent_key"],
            "flags": counter["flags"], "count": counter["parameters"][0],
        },
        "sounds": {"hit": sounds[4], "burst": sounds[5]},
        "range": struct.unpack("<f", read(0x5A013C, 4))[0],
        "minimum": struct.unpack("<f", read(0x5A03D8, 4))[0],
        "bags": [{"source_id": row["id"], "parent_id": row["parent_key"],
                  "matrix": row["matrix"], "travel": row["parameters"][0] / 128} for row in bags],
        "ropes": ropes,
    })
    print(f"{len(bags)} source bags, {len(ropes)} source ropes, one A52E and two HomeW_L1 effects")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", required=True, type=Path)
    parser.add_argument("--game-dir", required=True, type=Path)
    parser.add_argument("--generated", type=Path, default=PROJECT / "generated")
    args = parser.parse_args()
    source = args.source_project.resolve(strict=True)
    if args.generated.resolve().is_relative_to(source):
        parser.error("output must stay outside the source project")
    export(source, args.game_dir.resolve(strict=True), args.generated)


if __name__ == "__main__":
    main()
