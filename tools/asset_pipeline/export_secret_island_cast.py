#!/usr/bin/env python3
"""Export the sourced Secret Island pet, dialogue cast, and encounter SKLs."""

import argparse
import json
import shutil
from tempfile import TemporaryDirectory
from pathlib import Path
from collections import defaultdict

from export_port_assets import TextureStore, load_readers, write_json
from models import resolve_asset, write_player_model


ENCOUNTERS = ("oddfelt", "odebah", "century-fox", "uber-bear", "bambithump", "unfluffables")
CAST = (9, 246, 328, 336, 352, 378, 434, 525)


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", type=Path, required=True)
    parser.add_argument("--game-dir", type=Path, required=True)
    parser.add_argument("--generated", type=Path, required=True)
    args = parser.parse_args()
    source = args.source_project.resolve(strict=True)
    game = args.game_dir.resolve(strict=True)
    generated = args.generated.resolve(strict=True)
    if generated.is_relative_to(source):
        parser.error("Output must be outside the source project.")
    scene = read(generated / "final_l3/scene.json")
    digest = scene["source"]["sha256"]
    native = source / "lab/secret-island/scene"
    npcs = read(native / "story-npcs.json")
    if npcs["sha256"] != digest:
        raise ValueError("Source cast APOS revision mismatch")
    mesh_groups = defaultdict(set)
    story = []
    for index in CAST:
        row = next(row for row in npcs["records"] if row["index"] == index)
        actor = scene["placements"][index]
        if actor["matrix"] != row["matrix"] or actor["actor_type"] != row["type"]:
            raise ValueError(f"Source cast mismatch: {index}")
        start_bit = 16 if row["type"] == 0x9A02 else 2
        group = next((i + 1 for i in range(4) if row["flags"] & (start_bit << i)), 0)
        path = resolve_asset(game / "Skeletons", row["model"])
        mesh_groups[path].add(group)
        story.append(dict(id=actor["id"], path=path, matrix=row["constructor_matrix"],
                          type=row["type"], group=group))

    enemy_catalog = read(generated / "combat/enemies/final_l3.json")["profiles"]
    rates = next(iter(enemy_catalog.values()))["clip_rates"]
    regular = read(native / "source-enemies.json")
    blue = next(profile for profile in regular["profiles"] if profile["type"] == 0x7327).copy()
    blue_path = resolve_asset(game / "Skeletons", blue["model"])
    mesh_groups[blue_path].add(blue["variant"])
    if not blue["native_config_flags"] & 0x100:
        raise ValueError("Missing Dojo lethal-parent producer flag")
    if regular["sha256"] != digest:
        raise ValueError("Source Dojo revision mismatch")
    dojo = []
    for index in range(354, 364):
        actor = scene["placements"][index]
        record = next(row for row in regular["records"] if row["index"] == index)
        if (actor["actor_type"], actor["flags"], actor["parent"]) != (0x7327, 0x20, 199) \
                or record["parent"] != 199:
            raise ValueError(f"Source Dojo producer mismatch: {index}")
        dojo.append(dict(id=actor["id"], parent=actor["parent_key"], matrix=record["matrix"], profile=blue))
    props = {row["source_path"].casefold(): "res://generated/models/" + row["file"]
             for row in read(generated / "models/manifest.json")["models"]}
    blue["clip_rates"] = rates
    blue["weapon_angles"] = [1.6, 3.1415927410125732, 0.0]
    for slot in ("weapon", "hat"):
        reference = blue.get(slot)
        blue[f"{slot}_scene"] = props.get(("models/" + reference).casefold().replace(".r2", ".pml"), "") if reference else ""
    enemies = []
    for case in ENCOUNTERS:
        report = read(native / f"source-{case}.json")
        if report["sha256"] != digest:
            raise ValueError(f"Source encounter revision mismatch: {case}")
        for row in report["records"]:
            actor = scene["placements"][row["index"]]
            profile = report["profiles"][row["profile"]]
            if actor["actor_type"] != row["type"] or profile["type"] != row["type"] or actor["parent"] != row["parent"]:
                raise ValueError(f"Source encounter mismatch: {row['index']}")
            path = resolve_asset(game / "Skeletons", profile["model"])
            mesh_groups[path].add(profile["variant"])
            case_rates = ([0.4] * 7 if case == "unfluffables"
                          else [0.6 if i in (4, 5) else 0.4 for i in range(20)]
                          if case == "oddfelt" else rates)
            profile = {**profile, "clip_rates": case_rates}
            profile["weapon_angles"] = profile.get("weapon_angles", [1.6, 3.1415927410125732, 0.0])
            for slot in ("weapon", "hat"):
                reference = profile.get(slot)
                profile[f"{slot}_scene"] = props.get(("models/" + reference).casefold().replace(".r2", ".pml"), "") if reference else ""
            enemies.append(dict(id=actor["id"], path=path, matrix=row["matrix"], profile=profile))

    readers = load_readers(source)
    database = readers[1].read_tdb((game / "texdb.tdb").read_bytes())
    folder = generated / "final_l3_story"
    folder.mkdir(exist_ok=True)
    files = {}
    for path, groups in mesh_groups.items():
        key = "-".join(part.casefold() for part in path.relative_to(game / "Skeletons").with_suffix("").parts)
        output = folder / key
        output.mkdir(exist_ok=True)
        with TemporaryDirectory(dir=folder) as temporary:
            staging = Path(temporary)
            record = write_player_model(
                game, path, key, {"character_index": None, "roles": {}}, 30.0, database,
                readers, TextureStore, staging, preserve_mesh_groups=True, selected_groups=tuple(sorted(groups))
            )
            shutil.copytree(staging, output, dirs_exist_ok=True)
        prefix = "res://generated/" + str(output.relative_to(generated))
        files[path] = dict(scene=f"{prefix}/{key}.glb", clips=f"{prefix}/{key}.json",
                           clips_count=len(record["clips"]))
    for item in story:
        item["resources"] = files[item.pop("path")]
    for item in enemies:
        item["profile"]["resources"] = files[item.pop("path")]
    blue["resources"] = files[blue_path]
    write_json(folder / "manifest.json", {"source_sha256": digest, "story": story, "encounters": enemies, "dojo": dojo})
    print(f"Final_L3: {len(files)} SKL models for {len(story)} sourced NPCs and {len(enemies)} special encounters.")


if __name__ == "__main__":
    main()
