#!/usr/bin/env python3
"""Publish rescue placements from the retained constructor records."""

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
    reports = source / "reversed-game/reports"
    sys.path.insert(0, str(source / "reversed-game/tools"))
    from ffplayer_animation import executable_reader

    inputs = {}
    for path in reports.glob("*-npcs.json"):
        document = read(path)
        if document.get("level") and document.get("level_sha256") and "actors" in document:
            inputs[document["level"]] = document
    opening = read(reports / "undermill-npcs.json")
    opening["level_sha256"] = "05e977cd2239a5465bef0ab0517bc8db983442d6e8681f37e33b0d1d024f5007"
    inputs["homew_l1"] = opening

    reader = executable_reader((source / "orig_game/Fur Fighters/furfighters.exe").read_bytes())
    characters = struct.unpack("<6i", reader(0x5A6544, 24))

    def immediates(pc, table):
        samples = [None] * 6
        for offset in range(0, 60, 10):
            opcode, target, sample = struct.unpack("<HII", reader(pc + offset, 10))
            if opcode != 0x05C7 or target not in range(table, table + 24, 4):
                raise ValueError("Unexpected rescue sample table")
            samples[(target - table) // 4] = sample
        return samples

    def cue(identifier):
        bank = {0: "furfighters", 3: "space_bs"}[identifier >> 16]
        uri = f"audio/samples/{bank}/sample_{identifier & 0xFFFF:04d}.wav"
        if not (ASSETS / uri).exists():
            raise ValueError(f"Missing rescue sample {uri}")
        return "res://generated/" + uri

    sound = {
        "begin": cue(0x2F), "lift_start": cue(0x4C), "lift_loop": cue(0x4B),
        "departure": [cue(sample) for sample in immediates(0x49689F, 0x5CDC80)],
        "reaction": [cue(struct.unpack("<I", reader(0x5A8438 + index * 28, 4))[0]) for index in range(6)],
        "reaction_space": cue(struct.unpack("<I", reader(0x5A841C, 4))[0]),
        "reaction_pitch": struct.unpack("<HH", reader(0x5A6FA8, 4)),
        "distance": [struct.unpack("<f", reader(address, 4))[0] for address in (0x5A03D8, 0x5A013C)],
        "waiting": [cue(sample) for sample in immediates(0x496827, 0x5CDC60)],
        "hit": [cue(sample) for sample in immediates(0x496863, 0x5CDBA0)],
        "hit_pitch": struct.unpack("<I", reader(0x5A655C, 4))[0],
        "cry_range": struct.unpack("<f", reader(0x594570, 4))[0],
        "cry_pitch": struct.unpack("<II", reader(0x5A655C, 8)),
        "cry_distance": [struct.unpack("<f", reader(address, 4))[0] for address in (0x5A03F0, 0x5A0134)],
    }
    clips = []
    for row in read(ASSETS / "player/manifest.json")["players"]:
        index = row["character_index"]
        model = read((ASSETS / "player" / row["path"]).with_suffix(".json"))
        clip = struct.unpack("<I", reader(0x5A7E9C + 120 * index, 4))[0]
        clips.append(next(entry["animation_names"][0] for entry in model["clips"] if entry["source_index"] == clip))

    dog = read(ASSETS / "player/doggy.json")
    dog_clips = {entry["source_index"]: entry["animation_names"][0] for entry in dog["clips"]}
    digs = [{"clip": dog_clips[struct.unpack("<I", reader(clip, 4))[0]],
             "rate": struct.unpack("<f", reader(rate, 4))[0]}
            for clip, rate in ((0x5A7E8C, 0x5A71B8), (0x5A7E90, 0x5A71BC))]
    attached_maps = {"newyk_l1", "newyk_l2", "newyk_l3", "dam_l1", "dam_l2", "dam_l3", "space_l1", "space_l2"}
    catalog = {"format": "prototype.rescues.v1", "profiles": clips, "levels": {}, "special": {}, "deferred": {},
               "dig_animations": digs, "dig_passages": {}, "audio": sound}
    for native in sorted((PROJECT / "scenes/levels").glob("*.tscn")):
        key = native.stem
        level = read(ASSETS / key / "scene.json")
        actors = [row for row in level["placements"] if row["actor_type"] in (0x879D, 0x2376)]
        if not actors:
            continue
        report = inputs.get(key, {})
        known = {row["index"]: row for row in report.get("actors", [])}
        if report and report["level_sha256"] != level["source"]["sha256"]:
            raise ValueError(f"Rescue positions belong to another source revision for {key}")
        for placement in actors:
            observation = known.get(placement["index"])
            if placement["actor_type"] == 0x2376:
                if not observation:
                    continue
                parent = placement["parent"]
                if parent is not None and level["placements"][parent]["actor_type"] != 0x2376:
                    continue
                matrix = grounded_matrix(observation, placement)
                catalog["dig_passages"].setdefault(key, []).append({"id": placement["id"],
                    "target": placement["parent_key"], "matrix": matrix})
                continue
            if not observation:
                catalog["deferred"].setdefault(key, []).append(placement["id"])
                continue
            if observation["flags"] != placement["flags"] or observation["actor_type"] != 0x879D:
                raise ValueError(f"Stale rescue record {key}/{placement['id']}")
            species = observation["species"]
            if species != placement["parameters"][0] or observation["persistent_id"] is None:
                raise ValueError(f"Invalid ordinary child {key}/{placement['id']}")
            matrix = grounded_matrix(observation, placement)
            flags = placement["flags"]
            section = "levels" if placement["parent"] is None and flags in (0, 1) else "special"
            catalog[section].setdefault(key, []).append({"id": placement["id"], "species": species,
                "character": characters[species], "pid": observation["persistent_id"], "matrix": matrix,
                "flags": flags, "parent": placement["parent_key"], "attached": key in attached_maps and bool(flags & 0x10)})
    output = ASSETS / "rescues/catalog.json"
    output.parent.mkdir(exist_ok=True)
    output.write_text(json.dumps(catalog, indent=2) + "\n", encoding="utf-8")
    print(f"{sum(map(len, catalog['levels'].values()))} ordinary rescues; "
          f"{sum(map(len, catalog['special'].values()))} specialized rescues; "
          f"{sum(map(len, catalog['deferred'].values()))} missing poses; "
          f"{sum(map(len, catalog['dig_passages'].values()))} dig sites")


def grounded_matrix(observation, placement):
    matrix = observation["matrix"].copy()
    if observation["position"] != placement["position"] or matrix[12:15] == placement["position"]:
        matrix[12:15] = observation["position"]
    return matrix


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    export(parser.parse_args().source_project)
