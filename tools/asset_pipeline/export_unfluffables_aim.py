#!/usr/bin/env python3
"""Export source SKL aiming pivots used by Secret Island encounters."""

import argparse
import hashlib
import json
from pathlib import Path
from struct import iter_unpack
import sys

from export_port_assets import write_json
from models import resolve_asset


PROJECT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", required=True, type=Path)
    parser.add_argument("--game-dir", required=True, type=Path)
    parser.add_argument("--generated", default=PROJECT / "generated", type=Path)
    parser.add_argument("--encounter", choices=("unfluffables", "uber_bear"), default="unfluffables")
    args = parser.parse_args()
    source = args.source_project.resolve(strict=True)
    game = args.game_dir.resolve(strict=True)
    generated = args.generated.resolve(strict=True)
    if generated.is_relative_to(source):
        parser.error("Output must be outside the source project.")
    sys.path.insert(0, str(source / "reversed-game/tools"))
    from ffdeep import decode_pose, read_skl

    cast = generated / "final_l3_story"
    manifest = json.loads((cast / "manifest.json").read_text(encoding="utf-8"))
    uber = args.encounter == "uber_bear"
    source_id = "apos_0092" if uber else "apos_0203"
    record = next(row for row in manifest["encounters"] if row["id"] == source_id)
    profile = record["profile"]
    if uber:
        if profile["type"] != 0xB9E8 or profile["aim_bone"] != 8 or profile["aim_chain"] != list(range(8, 16)):
            raise ValueError("The B9E8 aiming chain differs from the confirmed source contract.")
        pivots = [profile["aim_bone"]]
    else:
        if profile["type"] != 0xBBA8 or profile["arm_pivots"] != [39, 15] or profile["head_pivots"] != [33, 2]:
            raise ValueError("The BBA8 aiming chain differs from the confirmed source contract.")
        pivots = profile["arm_pivots"] + profile["head_pivots"]
    path = resolve_asset(game / "Skeletons", profile["model"])
    source_bytes = path.read_bytes()
    digest = hashlib.sha256(source_bytes).hexdigest()
    clips_path = generated / profile["resources"]["clips"].removeprefix("res://generated/")
    if digest != json.loads(clips_path.read_text(encoding="utf-8"))["source_sha256"]:
        raise ValueError("Installed skeleton differs from the authored SKL.")
    skeleton = read_skl(source_bytes)
    endpoints = {str(bone): [] for bone in pivots}
    for _, samples in skeleton.clips:
        frames = [decode_pose(skeleton, frame) for frame, _ in iter_unpack("<II", samples)]
        for bone in pivots:
            endpoints[str(bone)].append([frame[bone][4:7] for frame in frames])
    data = {"format": f"prototype.{args.encounter}_aim.v1", "source_sha256": digest,
            "source_id": source_id, "endpoints": endpoints}
    if uber:
        # Native 004152F6 table for Bondbears, separate from ordinary bears.
        data["clip_rates"] = [0.6 if index in (4, 5) else 0.4 for index in range(len(skeleton.clips))]
    write_json(cast / f"{args.encounter}_aim.json", data)
    print(f"{profile['type']:04X}: {len(skeleton.clips)} clips and {len(pivots)} original skeletal endpoints")


if __name__ == "__main__":
    main()
