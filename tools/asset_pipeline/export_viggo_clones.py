#!/usr/bin/env python3
"""Export the three authored Final_BS selector-5 clone births and rig metadata."""

import argparse
import hashlib
import json
from pathlib import Path
from struct import iter_unpack
import sys

from export_port_assets import write_json
from models import resolve_asset


PROJECT = Path(__file__).resolve().parents[2]
KEY = "final_bs"
TYPE = 0x8F72
LIFTS = {52: (148, 53, 100), 53: (144, 52, 170), 87: (150, 54, 30)}
BODY = "bosses/final_bs/skeletons/bosses-viggo/bosses-viggo"


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def export(source, game, generated):
    sys.path[:0] = [str(source / "prototype"), str(source / "reversed-game/tools")]
    from ffdeep import decode_pose, read_skl
    import prepare_enemies as native

    if native.G.resolve() != game:
        raise ValueError("Clone profile tables must match the selected source dataset.")
    evidence = read_json(source / "lab/the-generals-lair/scene/source-viggo-clone.json")
    scene = read_json(generated / KEY / "scene.json")
    lpc = resolve_asset(game / "Levels", KEY + ".lpc")
    digest = hashlib.sha256(lpc.read_bytes()).hexdigest()
    if digest != evidence["sha256"] or digest != scene["source"]["sha256"]:
        raise ValueError("Imported Final_BS APOS and verified clone records disagree.")
    profile = next(row for row in native.profiles(KEY, include_clone=True) if row["type"] == TYPE)
    if profile != next(row for row in evidence["profiles"] if row["type"] == TYPE):
        raise ValueError("Original clone profile differs from the recorded source table.")
    model = resolve_asset(game / "Skeletons", profile["model"])
    model_bytes = model.read_bytes()
    if read_json(generated / (BODY + ".json"))["source_sha256"] != hashlib.sha256(model_bytes).hexdigest():
        raise ValueError("Installed Final_BS rig does not match the source clone SKL.")
    skeleton = read_skl(model_bytes)
    rates = [0.4, 0.4, 0.4, 0.4, 0.4, 0.4, 0.0, 0.0, 0.0, 0.4, 0.0, 0.0, 0.0, 0.8]
    if len(skeleton.clips) != len(rates):
        raise ValueError("Unexpected 8F72 clip table size.")
    endpoints = [[decode_pose(skeleton, frame)[29][4:7]
                  for frame, _ in iter_unpack("<II", samples)] for _, samples in skeleton.clips]
    weapon = "models/" + profile["weapon"].lower().replace(".r2", ".pml")
    submachine = next(row["file"] for row in read_json(generated / "models/manifest.json")["models"]
                      if row["source_path"].lower() == weapon)
    profile.update(resources={"scene": f"res://generated/{BODY}.glb",
                              "clips": f"res://generated/{BODY}.json"},
                   aim_endpoints=endpoints, clip_rates=rates, death_clips=[9, 13],
                   weapon_angles=[native.f32(1.6), native.f32(3.141592653589793), 0.0],
                   weapon_scene="res://generated/models/" + submachine, hat_scene="")
    records = {row["index"]: row for row in evidence["spawners"]}
    frames = scene["scripts"]
    placements = []
    for index, (owner, track, opening_frame) in LIFTS.items():
        raw = scene["placements"][index]
        parent = scene["placements"][owner]
        record = records[index]
        if (raw["actor_type"], raw["flags"], raw["parameters"], raw["parent"]) != (0x0186, 0x488, [0, 0, 5, 0], owner):
            raise ValueError(f"Unexpected creator role for Final_BS/{raw['id']}.")
        if (parent["actor_type"], parent["parameters"][0]) != (0xBC3F, track):
            raise ValueError(f"Unexpected lift script owner after {raw['id']}.")
        if ([50, 6, 0, index, -1] not in frames[track]["commands"]
                or [opening_frame, 6, 0, owner, 1] not in frames[61]["commands"]
                or [0, 18, 0, index, -1] not in frames[31]["commands"]):
            raise ValueError(f"Missing source activation or disable edge for {raw['id']}.")
        placements.append({"source_id": raw["id"], "type": TYPE, "birth_ray_height": 2.0,
                           "offset_y": record["matrix"][13] - raw["position"][1]})
    output = generated / "combat/viggo_clones"
    output.mkdir(parents=True, exist_ok=True)
    write_json(output / f"{KEY}.json", {"format": "prototype.bear_generators.v1", "key": KEY, "sha256": digest,
                                      "profiles": {str(TYPE): profile}, "placements": placements})
    write_json(output / "manifest.json", {"format": "prototype.ordinary_enemy_manifest.v1",
                                          "maps": [{"key": KEY, "actors": len(placements)}],
                                          "models": {profile["model"]: profile["resources"]}})
    print(f"8F72: {len(placements)} Final_BS lift generators, original 14-clip rig, named owner and disable edges verified")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", required=True, type=Path)
    parser.add_argument("--game-dir", required=True, type=Path)
    parser.add_argument("--generated", default=PROJECT / "generated", type=Path)
    args = parser.parse_args()
    source = args.source_project.resolve(strict=True)
    game = args.game_dir.resolve(strict=True)
    generated = args.generated.resolve(strict=True)
    if generated.is_relative_to(source):
        parser.error("Output must be outside the source project.")
    export(source, game, generated)


if __name__ == "__main__":
    main()
