#!/usr/bin/env python3
"""Read the six standard profiles and verified parentless character changers."""

import argparse
import json
from pathlib import Path
import struct
import sys


PROJECT = Path(__file__).resolve().parents[1]
ASSETS = PROJECT / "generated"


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def export(source):
    sys.path.insert(0, str(source / "reversed-game/tools"))
    from ffplayer_animation import executable_reader

    game = source / "orig_game/Fur Fighters"
    reader = executable_reader((game / "furfighters.exe").read_bytes())
    model_files = {row["source_path"].lower(): row["file"] for row in read(ASSETS / "models/manifest.json")["models"]}

    def model(path):
        return "res://generated/models/" + model_files[path.lower()]

    profiles = []
    for row in read(ASSETS / "player/manifest.json")["players"]:
        index = row["character_index"]
        portrait = reader(0x5a874c + index * 32, 32).split(b"\0", 1)[0].decode("ascii")
        death = struct.unpack("<I", reader(0x5a7e68 + index * 120, 4))[0]
        clips = read((ASSETS / "player" / row["path"]).with_suffix(".json"))["clips"]
        animations = {clip["source_index"]: clip["animation_names"][0] for clip in clips}

        def role(clip_address, rate_address=0):
            clip = struct.unpack("<I", reader(clip_address + index * 120, 4))[0]
            rate = struct.unpack("<f", reader(rate_address + index * 156, 4))[0] if rate_address else .5
            return {"clip": animations[clip], "rate": rate}
        profiles.append({
            "id": index,
            "actor": "res://generated/player/" + row["path"],
            "portrait": model("models/" + str(Path(portrait.replace("\\", "/")).with_suffix(".pml"))),
            "radius": struct.unpack("<f", reader(0x5a83f0 + index * 4, 4))[0],
            "speed": struct.unpack("<f", reader(0x5a8888 + index * 4, 4))[0] * 30,
            "death_clip": animations[death],
            "death_rate": struct.unpack("<f", reader(0x5a7200 + index * 156, 4))[0],
            "climb_bounds_bottom": struct.unpack("<f", reader(0x5a8360 + index * 24 + 8, 4))[0],
            "damage_bounds": struct.unpack("<6f", reader(0x5a8360 + index * 24, 24)),
            "climb": role(0x5a7e6c, 0x5a71b4),
            "ledge": role(0x5a7e7c),
            "glide": role(0x5a7e70, 0x5a71c0),
            "climb_side": [animations[7], animations[8]] if index == 1 else [],
        })
    if [row["id"] for row in profiles] != list(range(6)):
        raise ValueError("Invalid character profile order")

    snapshots = {}
    for path in sorted((source / "lab").rglob("changers.json")):
        snapshot = read(path)
        identifier = snapshot["level"], snapshot["level_sha256"]
        if identifier in snapshots and snapshot["records"] != snapshots[identifier]:
            raise ValueError(f"Conflicting retained changer positions for {identifier[0]}")
        snapshots[identifier] = snapshot["records"]

    levels = {}
    special = {}
    deferred = {}
    for path in sorted((PROJECT / "scenes/levels").glob("*.tscn")):
        key = path.stem
        level = read(ASSETS / key / "scene.json")
        authored = {row["index"]: row for row in level["placements"] if row["actor_type"] == 0x2B40}
        levels[key] = []
        if not authored:
            continue
        captured = snapshots[(key, level["source"]["sha256"])]
        if authored.keys() != {row["index"] for row in captured}:
            raise ValueError(f"Retained changer indices differ from {key}")
        for row in captured:
            placement = authored[row["index"]]
            if row["target"] != placement["parameters"][0] or row["flags"] != placement["flags"]:
                raise ValueError(f"Stale character changer record {key}/{placement['id']}")
            if not row["supported"]:
                deferred.setdefault(key, []).append(placement["id"])
                continue
            record = {"id": placement["id"], "target": row["target"], "flags": row["flags"], "matrix": row["matrix"],
                      "variant": row["variant"], "parent": placement["parent_key"]}
            if row["variant"] or row["parent"] is not None:
                special.setdefault(key, []).append(record)
            else:
                levels[key].append(record)

    destination = ASSETS / "characters/catalog.json"
    destination.parent.mkdir(exist_ok=True)
    destination.write_text(json.dumps({
        "format": "prototype.characters.v1",
        "shell": model("models/changesp3.pml"),
        "frame": model("models/changebit.pml"),
        "expansion": model("models/changesp2.pml"),
        "rotation_per_unit": struct.unpack("<3f", reader(0x594620, 4) + reader(0x5949e4, 4) + reader(0x5949e0, 4)),
        "profiles": profiles,
        "levels": levels,
        "special": special,
        "deferred": deferred,
    }, indent=2) + "\n", encoding="utf-8")
    print(f"{sum(map(len, levels.values()))} standard, {sum(map(len, special.values()))} specialized character changers, "
          f"{sum(map(len, deferred.values()))} unresolved")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    export(parser.parse_args().source_project)
