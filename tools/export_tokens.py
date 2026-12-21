#!/usr/bin/env python3
"""Publish retained token positions and native persistence ordinals for the campaign."""

import argparse
import hashlib
import json
from pathlib import Path
import sys

from asset_pipeline.source_scene_mode import CAMPAIGN_MODES

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "generated"
TOKEN = 0x6219


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def export(key, snapshot, lpc, persistent_constructor, read_apos, read_lpc):
    folder = ASSETS / key
    level = read(folder / "scene.json")
    raw = lpc.read_bytes()
    if snapshot["level_sha256"] != level["source"]["sha256"] or hashlib.sha256(raw).hexdigest() != snapshot["level_sha256"]:
        raise ValueError(f"Pickup positions belong to another revision of {key}")
    placements = next(read_apos(block, count) for tag, count, block in read_lpc(raw) if tag == b"APOS")
    observations = {row["index"]: row for row in snapshot["records"]}
    identifier = 0
    completed_identifier = 0
    items = []
    for place in placements:
        ordinal = None
        if persistent_constructor(place):
            ordinal = identifier
            identifier += 1
        completed = None
        if persistent_constructor(place, completed=True):
            completed = completed_identifier
            completed_identifier += 1
        if place["actor_type"] != TOKEN:
            continue
        index = place["index"]
        actor = level["placements"][index]
        row = observations.get(index)
        if row is None or ordinal is None or actor["actor_type"] != TOKEN or actor["flags"] & 0xE:
            raise ValueError(f"Unmapped token constructor {key}/{index}")
        if row.get("persistent_id", ordinal) != ordinal or not (row.get("flags", 1) & 1):
            raise ValueError(f"Unexpected retained token state {key}/{index}")
        items.append({"source_id": actor["id"], "persistent_id": ordinal,
                      "completed_persistent_id": completed, "position": row["position"]})
    target = folder / "tokens.json"
    data = {"format": "prototype.tokens.v1", "source_sha256": snapshot["level_sha256"], "tokens": items}
    temporary = target.with_suffix(".tmp")
    temporary.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    temporary.replace(target)
    print(f"{key}: {len(items)} verified token positions")
    return len(items)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    args = parser.parse_args()
    reverse_data = args.source_project / "reversed-game"
    sys.path.insert(0, str(reverse_data / "tools"))
    from ffpickups import persistent_constructor, read_apos, read_lpc

    snapshots = {}
    for path in sorted((reverse_data / "reports").glob("*pickup-positions.json")):
        values = read(path)
        for snapshot in values.get("maps", [values]):
            key = snapshot["level"]
            if key in snapshots:
                raise ValueError(f"Multiple snapshots for {key}")
            snapshots[key] = snapshot
    game_dir = args.source_project / "orig_game/Fur Fighters/Levels"
    assets = {path.stem.casefold(): path for path in game_dir.iterdir() if path.suffix.casefold() == ".lpc"}
    levels = sorted(key for key, row in read(ASSETS / "navigation.json")["levels"].items()
                    if row["scene_mode"] in CAMPAIGN_MODES and (ASSETS / key / "scene.json").is_file())
    count = sum(export(key, snapshots[key], assets[key], persistent_constructor, read_apos, read_lpc) for key in levels)
    print(f"{count} authored tokens across {len(levels)} levels")


if __name__ == "__main__":
    main()
