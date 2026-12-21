#!/usr/bin/env python3
"""Export the two live E195 rigs and the three source-notifying bears of Final_L2."""

import argparse
import json
import shutil
from tempfile import TemporaryDirectory
from pathlib import Path

from export_port_assets import TextureStore, load_readers, write_json
from models import resolve_asset, write_player_model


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
    scene = read(generated / "final_l2/scene.json")
    digest = scene["source"]["sha256"]
    native = source / "lab/v100/scene"
    npc_report = read(native / "story-npcs.json")
    enemy_report = read(native / "source-enemies.json")
    if any(report["sha256"] != digest for report in (npc_report, enemy_report)):
        raise ValueError("Source APOS revision mismatch")

    readers = load_readers(source)
    database = readers[1].read_tdb((game / "texdb.tdb").read_bytes())
    folder = generated / "final_l2_story"
    folder.mkdir(exist_ok=True)
    npcs = []
    for index in (86, 361):
        actor = scene["placements"][index]
        record = next(row for row in npc_report["records"] if row["index"] == index)
        if actor["actor_type"] != 0xE195 or actor["matrix"] != record["matrix"] or actor["flags"] != record["flags"]:
            raise ValueError(f"Source story placement mismatch: {index}")
        group = next((i + 1 for i in range(4) if actor["flags"] & (2 << i)), 0)
        path = resolve_asset(game / "Skeletons", record["model"])
        key = path.stem.casefold()
        output = folder / key
        output.mkdir(exist_ok=True)
        with TemporaryDirectory(dir=folder) as temporary:
            staging = Path(temporary)
            write_player_model(
                game, path, key, {"character_index": None, "roles": {}}, 30.0, database,
                readers, TextureStore, staging, preserve_mesh_groups=True, selected_groups=(group,),
            )
            shutil.copytree(staging, output, dirs_exist_ok=True)
        npcs.append({
            "id": actor["id"], "matrix": record["constructor_matrix"],
            "model": str((output / f"{key}.glb").relative_to(generated)),
            "metadata": str((output / f"{key}.json").relative_to(generated)),
        })

    enemy_profile = read(generated / "combat/enemies/final_l2.json")["profiles"][str(0xC258)]
    if not int(enemy_profile["native_config_flags"]) & 0x100:
        raise ValueError("Missing C258 notify-parent role")
    bear_rows = []
    for index in (92, 93, 94):
        actor = scene["placements"][index]
        record = next(row for row in enemy_report["records"] if row["index"] == index)
        if actor["actor_type"] != record["type"] or actor["parent"] != record["parent"] or actor["parent"] != 95:
            raise ValueError(f"Source lethal-parent mismatch: {index}")
        bear_rows.append({
            "id": actor["id"], "parent_id": actor["parent_key"], "matrix": record["matrix"],
            "profile": enemy_profile,
        })
    write_json(folder / "manifest.json", {"source_sha256": digest, "actors": npcs, "bears": bear_rows})
    print(f"Final_L2: {len(npcs)} native NPC groups and {len(bear_rows)} lethal-parent placements.")


if __name__ == "__main__":
    main()
