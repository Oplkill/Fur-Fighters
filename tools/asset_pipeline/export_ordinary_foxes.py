#!/usr/bin/env python3
"""Export authored F5BA profiles and the two verified 0186 selector-7 generators."""

import argparse
import hashlib
import json
from pathlib import Path
from struct import iter_unpack
import sys

from export_port_assets import TextureStore, load_readers, write_json
from models import resolve_asset, write_player_model


PROJECT = Path(__file__).resolve().parents[2]
FOX = 0xF5BA
APOS = {
    "angkr_l1": (294, 295, 296, 298, 299, 300, 301, 302, 303),
    "dino_hb": (47, 51),
    "dino_l2": (417, 427),
    "final_l1": (797, 868, 869, 870),
    "final_l3": (204, 205, 206, 500, 838, 839, 869, 870, 871),
    "space_hb": (75,),
    "space_l1": (25, 26, 225, 226, 227, 228),
    "space_l2": (125, 126, 160, 327, 459, 467, 468),
}
GENERATORS = {"dino_l1": (535, 537)}
VLF_PARENTS = {125: 547, 126: 549}
VLF_LEASH_METADATA = {467, 468}


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def export(source, game, generated, level):
    sys.path[:0] = [str(source / "prototype"), str(source / "reversed-game/tools")]
    from ffdeep import decode_pose, read_ground_scene, read_pgms, read_skl
    from ffintegration import world_trace
    from fftool import read_lpc, read_tdb
    import prepare_enemies as native

    if native.G.resolve() != game:
        raise ValueError("Enemy profile tables must match the selected source dataset.")
    readers = load_readers(source)
    database = read_tdb((game / "texdb.tdb").read_bytes())
    props = {row["source_path"].casefold(): "res://generated/models/" + row["file"]
             for row in read_json(generated / "models/manifest.json")["models"]}
    levels = {path.stem.casefold(): path for path in (game / "Levels").iterdir() if path.suffix.lower() == ".lpc"}
    models = {}
    endpoints = {}
    maps = []
    generators = []
    ground_hits = 0
    for key, indices in (APOS | GENERATORS).items():
        if level is not None and key != level:
            continue
        raw = levels[key].read_bytes()
        digest = hashlib.sha256(raw).hexdigest()
        scene = read_json(generated / key / "scene.json")
        if digest != scene["source"]["sha256"]:
            raise ValueError(f"Imported APOS and supplied LPC disagree for {key}.")
        profile = next(row for row in native.profiles(key) if row["type"] == FOX)
        path = resolve_asset(game / "Skeletons", profile["model"].replace(".r2", ".skl"))
        if path not in models:
            stem = "-".join(part.casefold() for part in path.relative_to(game / "Skeletons").with_suffix("").parts)
            relative = f"combat/enemies/models/{stem}"
            output = generated / relative
            output.mkdir(parents=True, exist_ok=True)
            skeleton_bytes = path.read_bytes()
            model = output / (stem + ".glb")
            clips = output / (stem + ".json")
            if not model.is_file() or not clips.is_file() or read_json(clips)["source_sha256"] != hashlib.sha256(skeleton_bytes).hexdigest():
                write_player_model(game, path, stem, {"character_index": None, "roles": {}},
                                   30.0, database, readers, TextureStore, output, preserve_mesh_groups=True)
            root = f"res://generated/{relative}/{stem}"
            models[path] = {"scene": root + ".glb", "clips": root + ".json"}
            skeleton = read_skl(skeleton_bytes)
            if len(skeleton.clips) != 15:
                raise ValueError(f"Unexpected number of native Fox clips in {path}.")
            endpoints[path] = [[decode_pose(skeleton, frame)[2][4:7]
                                for frame, _ in iter_unpack("<II", samples)]
                               for _, samples in skeleton.clips]
        # 0043EC5E uses the same two pistol grips (1.6f, pi, 0).
        profile.update(resources=models[path], aim_endpoints=endpoints[path], clip_rates=[0.4] * 15,
                       weapon_angles=[native.f32(1.6), native.f32(3.141592653589793), 0.0])
        for kind in ("weapon", "hat"):
            reference = profile[kind]
            profile[kind + "_scene"] = props["models/" + reference.casefold().replace(".r2", ".pml")] if reference else ""
        mesh = read_pgms(next(chunk for tag, _, chunk in read_lpc(raw) if tag == b"PGMS"))
        world = read_ground_scene(mesh.tail)
        births = key in GENERATORS
        placements = []
        for index in indices:
            row = scene["placements"][index]
            expected_flags = 0x83 if births else 0x31 if key == "space_hb" else 0
            if key == "space_l2" and index in VLF_PARENTS:
                expected_flags = 4
                if row["parent"] != VLF_PARENTS[index] or scene["placements"][row["parent"]]["actor_type"] != 0xdf05:
                    raise ValueError(f"Unexpected parent for {key}/{row['id']}.")
            if key == "space_l2" and index in VLF_LEASH_METADATA:
                # Factory 0043F202 does not carry APOS 0x400 into actor+78.
                expected_flags = 0x400
                if row["parameters"] != [6400, 0, 0, 0] or row["parent"] is not None:
                    raise ValueError(f"Unexpected source parameter for {key}/{row['id']}.")
            if row["index"] != index or row["actor_type"] != (0x0186 if births else FOX) or row["flags"] != expected_flags:
                raise ValueError(f"Unexpected constructor variant for {key}/{row['id']}.")
            x, y, z = row["position"]
            hit, point, _, section = world_trace(mesh, world, (x, native.f32(y + 2), z),
                                                 (x, native.f32(y - 100), z), 0xe700)
            grounded_y = native.f32(point[1] + native.fl(0x5944b0))
            ground_hits += bool(hit)
            if births:
                if row["parameters"] != [0, 1, 7, 0]:
                    raise ValueError(f"Unexpected selector or quota for {key}/{row['id']}.")
                placements.append({"source_id": row["id"], "offset_y": grounded_y - y,
                                   "type": FOX, "birth_ray_height": 2.0})
                continue
            matrix = row["matrix"].copy()
            matrix[13] = grounded_y
            placements.append({"source_id": row["id"], "source_index": index, "actor_type": FOX,
                               "parent_id": row["parent_key"], "source_flags": row["flags"],
                               "matrix": matrix, "ground_hit": bool(hit), "ground_section": section})
        output = generated / "combat" / ("fox_generators" if births else "foxes")
        output.mkdir(parents=True, exist_ok=True)
        write_json(output / f"{key}.json", {
            "format": "prototype.bear_generators.v1" if births else "prototype.ordinary_enemies.v1",
            "key": key, "sha256": digest, "profiles": {str(FOX): profile}, "placements": placements,
        })
        (generators if births else maps).append({"key": key, "actors": len(placements)})

    resources = {str(path.relative_to(game / "Skeletons")): entry for path, entry in models.items()}
    for folder, rows in (("foxes", maps), ("fox_generators", generators)):
        if not rows:
            continue
        manifest = generated / "combat" / folder / "manifest.json"
        variants = resources
        if level is not None and manifest.is_file():
            previous = read_json(manifest)
            rows = sorted([row for row in previous["maps"] if row["key"] != level] + rows, key=lambda row: row["key"])
            variants = previous["models"] | resources
        write_json(manifest, {
            "format": "prototype.ordinary_enemy_manifest.v1", "maps": rows, "models": variants,
        })
    print(f"F5BA: {sum(row['actors'] for row in maps)} placed in {len(maps)} maps, "
          f"{sum(row['actors'] for row in generators)} dormant selectors, {len(models)} SKLs, "
          f"{ground_hits} constructor ground hits")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", required=True, type=Path)
    parser.add_argument("--game-dir", required=True, type=Path)
    parser.add_argument("--generated", default=PROJECT / "generated", type=Path)
    parser.add_argument("--level", choices=sorted(APOS | GENERATORS))
    args = parser.parse_args()
    source = args.source_project.resolve(strict=True)
    game = args.game_dir.resolve(strict=True)
    generated = args.generated.resolve(strict=True)
    if generated.is_relative_to(source):
        parser.error("Output must be outside the source project.")
    export(source, game, generated, args.level)


if __name__ == "__main__":
    main()
