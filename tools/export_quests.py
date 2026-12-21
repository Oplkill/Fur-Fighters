#!/usr/bin/env python3
"""Extract quest poses, stable IDs and localized item names from retained source data."""

import argparse
import csv
import hashlib
import io
import json
from pathlib import Path
import re
import struct
import sys

PROJECT = Path(__file__).resolve().parents[1]
ASSETS = PROJECT / "generated"
KINDS = {0x0AC2, 0x4416, 0x49EF, 0x4BD5}
LANGUAGES = {"en": "eng", "de": "ger", "es": "spn", "fr": "fr", "it": "itl", "ja": "jpn"}


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def read_packet(path, expected_hash, city=False):
    buffer = io.BytesIO(path.read_bytes())

    def integer():
        return struct.unpack("<I", buffer.read(4))[0]

    if buffer.read(8) != (b"FFQCH001" if city else b"FFMUS001") or buffer.read(64).decode("ascii") != expected_hash:
        raise ValueError(f"Wrong quest source hash in {path}")
    for _ in range(integer()):
        width, height = integer() & 65535, integer()
        buffer.seek(width * height * 4, io.SEEK_CUR)
    if city:
        return [struct.unpack("<Ii16f", buffer.read(72)) for _ in range(integer())], {}
    for _ in range(integer()):
        integer()  # Model ID is resolved through the published modern catalog.
        for _ in range(integer()):
            info = integer()
            if info & (64 << 16):
                buffer.seek(28, io.SEEK_CUR)
            buffer.seek(integer() * 36, io.SEEK_CUR)
    items = [struct.unpack("<Ii16f", buffer.read(72)) for _ in range(integer())]
    sequences = {}
    for _ in range(integer()):
        index, length = integer(), integer()
        sequences[index] = buffer.read(length).decode("ascii")
    return items, sequences


def text_items(path):
    # Each supplied translation uses the encoding of its native edition.
    code_page = "cp932" if path.stem.endswith("_jpn") else "cp1252"
    rows = csv.reader(io.StringIO(path.read_text(encoding=code_page, errors="replace")))
    return {int(row[0]): row[1:] for row in rows if len(row) >= 3 and row[0].strip().isdigit()}


def persistent_indices(placements):
    indexed = {}
    for row in placements:
        kind = row["actor_type"]
        flags = row["flags"]
        present = kind in {0x767E, 0xB9E8, 0x7DD2, 0xAB76, 0x4416, 0x49EF, 0x4BD5, 0x6219}
        present = present or (kind in {0xC258, 0xE11D, 0x7327} and flags & 0x800 and not flags & 0x200)
        present = present or (kind == 0x879D and not flags & 0x40) or (kind == 0x0AC2 and not flags & 0x20)
        if present:
            indexed[row["index"]] = len(indexed)
    return indexed


def export(source):
    game = source / "orig_game/Fur Fighters"
    models = {row["source_path"].casefold(): row["file"] for row in read_json(ASSETS / "models/manifest.json")["models"]}
    base_names = text_items(game / "items.txt")
    localized = {key: text_items(game / f"items_{suffix}.txt") for key, suffix in LANGUAGES.items()}
    actor_catalog = {}
    sequences_catalog = {}
    source_digests = {}
    unsupported = {}
    packets = source / "lab/native-tasks/packets"

    for native in sorted((PROJECT / "scenes/levels").glob("*.tscn")):
        key = native.stem
        scene = read_json(ASSETS / key / "scene.json")
        if scene["source"]["sha256"] != hashlib.sha256((game / scene["source"]["path"]).read_bytes()).hexdigest():
            raise ValueError(f"Unexpected source revision for {key}")
        placements = scene["placements"]
        packet = packets / key / "museum.ffcache"
        items, sequence_rows = read_packet(packet, scene["source"]["sha256"]) if packet.is_file() else ([], {})
        if key == "newyk_l1":
            items, sequence_rows = read_packet(packets / key / "quack-chains.ffcache", scene["source"]["sha256"], city=True)
        if key == "newyk_l2":
            basketball = (packets / key / "basketball.ffcache").read_bytes()
            if basketball[:8] != b"FFBASK03" or basketball[8:72].decode("ascii") != scene["source"]["sha256"]:
                raise ValueError("Wrong Lower East Quack basketball packet")
            reward, socket, *pose = struct.unpack_from("<II16f", basketball, len(basketball) - 96)
            persistent = persistent_indices(placements)
            if (persistent[295], persistent[296]) != (socket, reward) or any(
                placements[index]["actor_type"] != 0x4BD5 for index in (598, 786)
            ):
                raise ValueError("Lower East taxi or guard-cage persistence records differ from source allocation")
            items.extend(((295, socket, *placements[295]["matrix"]), (296, reward, *pose),
                          (598, persistent[598], *placements[598]["matrix"]),
                          (786, persistent[786], *placements[786]["matrix"])))
        source_digests[key] = scene["source"]["sha256"]
        actor_catalog[key] = []
        for index, pid, *matrix in items:
            row = placements[index]
            actor_type = row["actor_type"]
            if actor_type not in KINDS or not 0 <= pid < 256:
                raise ValueError(f"Wrong quest owner {key}/{index}")
            item = -1 if actor_type == 0x4BD5 else row["parameters"][1 if actor_type == 0x4416 else 0]
            resource = ""
            if item >= 0:
                names = localized["en"] if key in {"final_l2", "final_l3"} else base_names
                path = names[item][1].replace("\\", "/")
                model = "models/" + str(Path(path).with_suffix(".pml")).casefold()
                resource = "res://generated/models/" + models[model]
            actor_catalog[key].append({
                "id": row["id"], "type": actor_type, "item": item, "pid": pid,
                "flags": row["flags"], "parent": row["parent_key"], "parameters": row["parameters"],
                "pose": matrix, "model": resource,
            })
        represented = {row["id"] for row in actor_catalog[key]}
        missing = [row["id"] for row in placements if row["actor_type"] in {0x0AC2, 0x4416, 0x49EF}
                   and row["id"] not in represented]
        if missing:
            unsupported[key] = missing
        for row in placements:
            if row["actor_type"] != 0xF3B3:
                continue
            text = scene["text"][row["parameters"][0] - 1]
            if not re.fullmatch(r"[0-9]+(?:;[0-9]+)*;?", text) or sequence_rows.get(row["index"], text) != text:
                raise ValueError(f"Invalid TEXT sequence {key}/{row['id']}")
            sequences_catalog.setdefault(key, []).append({
                "id": row["id"], "flags": row["flags"], "parent": row["parent_key"], "text": text,
            })

    sys.path.insert(0, str(source / "reversed-game/tools"))
    from ffplayer_animation import executable_reader

    reader = executable_reader((game / "furfighters.exe").read_bytes())
    profiles = {}
    player = ASSETS / "player"
    for row in read_json(player / "manifest.json")["players"]:
        index = row["character_index"]
        clips = {c["source_index"]: c for c in read_json((player / row["path"]).with_suffix(".json"))["clips"]}
        pickup = clips[struct.unpack("<I", reader(0x5A7E88 + 120 * index, 4))[0]]
        use = clips[struct.unpack("<I", reader(0x5A7EA8 + 120 * index, 4))[0]]
        primary_sample = next((i for i, row in enumerate(pickup["samples"]) if row[1] & 1), None)
        profiles[index] = {
            "pickup": pickup["animation_names"][0], "pickup_rate": .24,
            "pickup_event_after": 180 if primary_sample is None else int(primary_sample / .24 + .999999),
            "use": use["animation_names"][0], "use_rate": struct.unpack("<f", reader(0x5A7218 + 156 * index, 4))[0],
        }
    output = ASSETS / "quests/catalog.json"
    output.parent.mkdir(exist_ok=True)
    output.write_text(json.dumps({
        "format": "prototype.quests.v1", "maps": actor_catalog, "sequences": sequences_catalog,
        "names": {key: {index: line[0] for index, line in rows.items()} for key, rows in localized.items()},
        "profiles": profiles, "unsupported": unsupported, "source_sha256": source_digests,
        "use_duration": struct.unpack("<I", reader(0x5A8C60, 4))[0],
        "use_offset": struct.unpack("<f", reader(0x5A8C64, 4))[0],
        "toss_scale": struct.unpack("<f", reader(0x594924, 4))[0],
        "toss_damping": struct.unpack("<f", reader(0x594920, 4))[0],
    }, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"{sum(map(len, actor_catalog.values()))} source quest actors, {sum(map(len, sequences_catalog.values()))} TEXT sequences, "
          f"{sum(map(len, unsupported.values()))} scoped placements awaiting their owner.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    export(parser.parse_args().source_project)
