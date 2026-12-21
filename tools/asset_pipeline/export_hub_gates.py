#!/usr/bin/env python3
"""Export immutable requirements and persistent actor IDs for source hubs."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import struct
import sys

from media import static_tables
from navigation import replace_json

HUBS = {
    "homew_hb": (1, 6),
    "newyk_hb": (4, 6), "dam_hb": (4, 7), "dino_hb": (4, 5),
    "space_hb": (4, 5), "angkr_hb": (3, 4), "final_hb": (0, 0),
}
COMPLETION_CHECKS = {
    "homew_hb": (355,),
    "angkr_hb": (155,),
    "final_hb": (11, 14),
}


def export(source, game, navigation, key):
    sys.path.insert(0, str(source / "reversed-game/tools"))
    from ffdeep import placement_parameters, read_apos
    from fflevel_navigation import settings
    from ffpickups import persistent_constructor
    from fftool import read_lpc

    raw = (game / "Levels" / f"{key}.lpc").read_bytes()
    nav = json.loads(navigation.read_text(encoding="utf-8"))["levels"]
    digest = hashlib.sha256(raw).hexdigest()
    if nav[key]["source_sha256"] != digest:
        raise ValueError("Hub does not match the exported navigation fingerprint")
    destination_keys = {item["level_id"]: name for name, item in nav.items()
                        if item["level_id"] is not None}
    read = static_tables(game)
    config = settings(game / "levels.txt")
    rows = next(read_apos(data, count) for tag, count, data in read_lpc(raw) if tag == b"APOS")
    gates = {}
    memories = {}
    pid = 0
    for row in rows:
        actor = row["actor_type"]
        stable_id = f"apos_{row['index']:04d}"
        if persistent_constructor(row):
            if actor == 0x4BD5:
                memories[stable_id] = pid
            pid += 1
        if actor != 0xC00A:
            continue
        world, stage, _, _ = placement_parameters(row)["parameters"]
        destination = struct.unpack("<I", read(0x5A36E8 + world * 0x44 + stage * 4, 4))[0]
        map_key = destination_keys[destination]
        record = config[map_key]
        tokens = int(re.match(r"\s*([+-]?\d+)", str(record.get("req tokens", 0)))[1])
        gates[stable_id] = {
            "destination": map_key, "native_level": destination,
            "tokens": tokens, "babies": int(record.get("req babies", 0)),
        }
    if (len(gates), len(memories)) != HUBS[key]:
        raise ValueError(f"Unexpected {key} gate or memory population")
    movers = set()
    exported = json.loads((navigation.parent / key / "scene.json").read_text(encoding="utf-8"))
    if exported["source"]["sha256"] != digest:
        raise ValueError("Hub script export does not match the source fingerprint")
    scripts = exported["scripts"]
    for gate_id in gates:
        gate_index = int(gate_id.split("_")[1])
        success_script = placement_parameters(rows[gate_index])["parameters"][2]
        for _, message, _, target, _ in scripts[success_script]["commands"]:
            if message != 17 or target < 0 or rows[target]["actor_type"] != 0x4F9F:
                continue
            parent = rows[target]["parent"]
            if parent is not None and rows[parent]["actor_type"] == 0x9871:
                movers.add(f"apos_{parent:04d}")
    if key == "final_hb":
        for index in (16, 17, 18, 19):
            row = rows[index]
            parent = row["parent"]
            if row["actor_type"] != 0x4F9F or parent is None or rows[parent]["actor_type"] != 0x9871:
                raise ValueError("Final_HB contact is missing its original mover")
            movers.add(f"apos_{parent:04d}")
    completion_checks = {}
    for index in COMPLETION_CHECKS.get(key, ()):
        row = exported["placements"][index]
        world, stage, _, _ = row["parameters"]
        if row["actor_type"] != 0x8F38 or row["flags"] != 2 or row["parent"] is None:
            raise ValueError(f"{key} completion trigger APOS {index} is incompatible")
        destination = struct.unpack("<I", read(0x5A36E8 + world * 0x44 + stage * 4, 4))[0]
        completion_checks[row["id"]] = destination_keys[destination]
    launch_controllers = []
    presentation_tracks = []
    if key == "homew_hb":
        for index in (390, 324):
            if rows[index]["actor_type"] != 0x9871:
                raise ValueError("The Village subway mover no longer matches its APOS family")
            movers.add(f"apos_{index:04d}")
        presentation_tracks = [4, 14, 16, 18, 19, 60]
    if key == "space_hb":
        for index, exit_id in ((178, 0), (184, 19)):
            row = rows[index]
            track = placement_parameters(row)["parameters"][0]
            if row["actor_type"] != 0xBC3F or [250, 6, 0, exit_id, -1] not in scripts[track]["commands"]:
                raise ValueError("Space_HB launch script does not match its authored recipient")
            launch_controllers.append(f"apos_{index:04d}")
    wind_centers = {}
    if key == "final_hb":
        for character in range(6):
            bounds = struct.unpack("<6f", read(0x5A8360 + character * 24, 24))
            wind_centers[str(character)] = [
                (bounds[i] + bounds[i + 1]) * 0.5 for i in range(0, 6, 2)
            ]
    return {"format": "prototype.hub_gates.v1", "level": key, "sha256": digest,
            "gates": gates, "memories": memories, "movers": sorted(movers, reverse=True),
            "launch_controllers": launch_controllers, "completion_checks": completion_checks,
            "wind_centers": wind_centers, "presentation_tracks": presentation_tracks}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", type=Path, required=True)
    parser.add_argument("--game-dir", type=Path, required=True)
    parser.add_argument("--level", choices=HUBS, default="newyk_hb")
    parser.add_argument("--navigation", type=Path, default=Path("generated/navigation.json"))
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    source = args.source_project.resolve(strict=True)
    game = args.game_dir.resolve(strict=True)
    output = (args.output or args.navigation.parent / args.level / "gates.json").resolve()
    if output.is_relative_to(source) or output.is_relative_to(game):
        parser.error("gate metadata output must be outside the source project and assets")
    replace_json(output, export(source, game, args.navigation, args.level))


if __name__ == "__main__":
    main()
