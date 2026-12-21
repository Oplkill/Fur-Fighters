#!/usr/bin/env python3
"""Export source-backed ordinary bear profiles and placements for the Godot combat pool."""

import argparse
import hashlib
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory

from asset_pipeline.source_scene_mode import PLAYABLE_MODES
from export_pickups import read_json, write_json

PROJECT = Path(__file__).resolve().parents[1]
BEARS = {0xC258, 0xE11D, 0x7327}
CROCODILE = 0xA957
CROCODILE_RATES = [0.4, 0.6, 0.4, 0.4, 0.4, 1.0, 1.0, 0.4, 0.4, 0.4, 0.4, 0.8, 0.8, 0.8, 0.4, 0.8]
PEACOCK = 0xFC52
PEACOCK_RATES = [0.6, 0.4, 0.6, 0.4, 0.8, 0.4, 0.8, 0.4, 0.4, 0.4, 0.8, 0.8]
ARMADILLO = 0x96F2
ARMADILLO_RATES = [0.4, 0.4, 0.4, 0.4, 0.4, 0.6, 0.8, 0.8]
CHAMELEON = 0xB478
CHAMELEON_RATES = [0.4, 0.4, 0.4, 0.4, 0.4, 0.6, 0.8, 0.6, 0.6, 0.6]
SHRIMP = 0x95DF
SHRIMP_RATES = [0.4, 0.4, 0.4, 0.4, 0.4, 0.6, 0.8, 0.6, 0.6]
GRONDA = 0x698A
GRONDA_RATES = [0.4, 0.4, 0.6, 0.4, 0.4, 0.4]
PEACOCK_EXTRAS = {
    "angkr_l2": {410, 411},
    "dam_l2": {168},
    "dino_l1": {109, 410, 616, 642, 643},
    "final_l1": {445, 532, 533, 574, 803},
    "newyk_l2": {60},
    "newyk_l3": {68, 333, 372, 373, 635, 734},
}
PATROL_MAPS = {"newyk_l1", "newyk_l2", "newyk_l3"}
CHILD_TYPES = {0: 0xC258, 1: 0xE11D, 2: 0x7327, 3: CROCODILE, 4: PEACOCK, 6: ARMADILLO}
GENERATOR_PATROLS = {
    "angkr_l3": {534, 535, 536},
    "angkr_l2": {387},
    "newyk_l1": {137, 352, 353, 556, 557},
    "newyk_l2": {70, 89},
    "space_hb": {69},
}
# The two parked delivery vans emit these route-following bears from their
# cargo space. Other DF05 patrol generators have no carrier to exclude.
DELIVERY_VANS = {70: "apos_0075", 89: "apos_0076"}
# Ground constructors trace from two units above APOS. A higher origin can hit
# the roof of a building over the authored street spawn.
BEAR_GROUND_RAY_HEIGHT = 2.0


def export(source, game, generated, mode, level=None):
    sys.path[:0] = [str(source / "prototype"), str(source / "reversed-game/tools"),
                    str(PROJECT / "tools/asset_pipeline")]
    from export_port_assets import TextureStore, load_readers
    from ffintegration import world_trace
    from models import resolve_asset, write_player_model
    import prepare_enemies as native
    from ffdeep import decode_pose, read_ground_scene, read_pgms, read_skl
    from struct import iter_unpack
    from fftool import read_lpc, read_tdb

    if native.G.resolve() != game:
        raise ValueError("The source enemy profile reader is bound to the selected source project's game dataset")
    readers = load_readers(source)
    database = read_tdb((game / "texdb.tdb").read_bytes())
    navigation = read_json(generated / "navigation.json")["levels"]
    model_manifest = read_json(generated / "models/manifest.json")["models"]
    props = {
        row["source_path"].casefold(): "res://generated/models/" + row["file"]
        for row in model_manifest
    }
    model_root = generated / "combat" / "enemies"
    output = generated / "combat" / mode
    patrols = mode == "patrols"
    generators = mode == "generators"
    crocodiles = mode == "crocodiles"
    peacocks = mode == "peacocks"
    armadillos = mode == "armadillos"
    chameleons = mode == "chameleons"
    shrimp = mode == "shrimp"
    gronda = mode == "gronda"
    admitted = read_generator_scope(source) if generators else {}
    models = {}
    aim_endpoints = {}
    maps = []
    for key, entry in navigation.items():
        if level is not None and key != level:
            continue
        scene_path = generated / key / "scene.json"
        if (patrols and key not in PATROL_MAPS) or (generators and key not in admitted):
            continue
        if entry.get("scene_mode") not in PLAYABLE_MODES or not scene_path.is_file():
            continue
        scene = read_json(scene_path)
        if generators:
            route_ids = GENERATOR_PATROLS.get(key, set())
            rows = [row for row in scene["placements"] if row["index"] in admitted[key]
                    and row["actor_type"] == 0x0186 and row["parameters"][2] in CHILD_TYPES
                    and not row["flags"] & 0x200
                    and (not row["flags"] & 0x20 or row["index"] in route_ids)]
        elif crocodiles:
            rows = [row for row in scene["placements"] if row["actor_type"] == CROCODILE
                    and (not row["flags"] & 0x1C
                         or key == "space_hb" and row["flags"] == 8
                         or key == "dam_l2" and row["index"] in (156, 157)
                         or key == "angkr_l2" and row["flags"] == 0x10)]
        elif peacocks:
            extras = PEACOCK_EXTRAS.get(key, set())
            rows = [row for row in scene["placements"] if row["actor_type"] == PEACOCK
                    and (not row["flags"] & ~7 or row["index"] in extras)]
        elif armadillos:
            rows = [row for row in scene["placements"] if row["actor_type"] == ARMADILLO and row["flags"] in (0, 1)]
        elif chameleons:
            rows = [row for row in scene["placements"] if row["actor_type"] == CHAMELEON
                    and (row["flags"] == 0 or key == "angkr_l3" and row["index"] == 28 and row["flags"] == 9)]
        elif shrimp:
            rows = [row for row in scene["placements"] if row["actor_type"] == SHRIMP
                    and (row["flags"] == 0 or key == "angkr_l1" and row["index"] in (173, 188) and row["flags"] == 1)]
        elif gronda:
            rows = [row for row in scene["placements"] if row["actor_type"] == GRONDA and not row["flags"] & ~1]
        else:
            selected_flags = 2 if patrols else 0
            rows = [row for row in scene["placements"] if row["actor_type"] in BEARS and row["flags"] == selected_flags]
        if not rows:
            continue
        raw_path = next(path for path in (game / "Levels").iterdir() if path.name.casefold() == f"{key}.lpc")
        raw = raw_path.read_bytes()
        digest = hashlib.sha256(raw).hexdigest()
        if digest != scene["source"]["sha256"]:
            raise ValueError(f"Source revision mismatch for {key}")
        mesh = read_pgms(next(chunk for tag, _, chunk in read_lpc(raw) if tag == b"PGMS"))
        world = read_ground_scene(mesh.tail)
        wanted = {CHILD_TYPES[row["parameters"][2]] if generators else row["actor_type"] for row in rows}
        profiles = {}
        for profile in native.profiles(key, include_peacock=PEACOCK in wanted, include_gronda=GRONDA in wanted):
            if profile["type"] not in wanted:
                continue
            reference = profile["model"].replace(".r2", ".skl")
            if reference not in models:
                path = resolve_asset(game / "Skeletons", reference)
                model_key = "-".join(part.casefold() for part in path.relative_to(game / "Skeletons").with_suffix("").parts)
                folder = model_root / "models" / model_key
                folder.mkdir(parents=True, exist_ok=True)
                if not all((folder / (model_key + suffix)).exists() for suffix in (".glb", ".json")):
                    with TemporaryDirectory(dir=folder.parent) as temporary:
                        stage = Path(temporary)
                        write_player_model(game, path, model_key, {"character_index": None, "roles": {}},
                                           30.0, database, readers, TextureStore, stage, preserve_mesh_groups=True)
                        for suffix in (".glb", ".json"):
                            name = model_key + suffix
                            (stage / name).replace(folder / name)
                root = "res://generated/combat/enemies/models/"
                models[reference] = {"scene": root + f"{model_key}/{model_key}.glb",
                                     "clips": root + f"{model_key}/{model_key}.json"}
            profile["resources"] = models[reference]
            if chameleons or shrimp:
                if reference not in aim_endpoints:
                    skeleton = read_skl(resolve_asset(game / "Skeletons", reference).read_bytes())
                    aim_endpoints[reference] = [
                        [decode_pose(skeleton, frame)[profile["aim_pivot"]][4:7]
                         for frame, _ in iter_unpack("<II", samples)]
                        for _, samples in skeleton.clips
                    ]
                profile["aim_endpoints"] = aim_endpoints[reference]
            rates = {CROCODILE: CROCODILE_RATES, PEACOCK: PEACOCK_RATES, ARMADILLO: ARMADILLO_RATES,
                     CHAMELEON: CHAMELEON_RATES, SHRIMP: SHRIMP_RATES, GRONDA: GRONDA_RATES}
            profile["clip_rates"] = rates.get(profile["type"], native.DAMAGE["clip_rates"])
            profile.setdefault("weapon_angles", [1.6, 3.1415927410125732, 0.0])
            for field in ("weapon", "hat"):
                key_path = "models/" + (profile.get(field) or "").casefold().replace(".r2", ".pml")
                profile[field + "_scene"] = props.get(key_path, "")
            profiles[str(profile["type"])] = profile
        placements = []
        for row in rows:
            x, y, z = row["position"]
            if generators:
                offset = 0.0
                if not row["flags"] & 0x100:
                    _, point, _, _ = world_trace(mesh, world, (x, native.f32(y + BEAR_GROUND_RAY_HEIGHT), z),
                                                (x, native.f32(y - 100), z), 0xe700)
                    offset = native.f32(point[1] + native.fl(0x5944B0)) - y
                route = row["index"] in route_ids
                if route:
                    validate_route(row, scene["placements"])
                placements.append({
                    "source_id": row["id"], "offset_y": offset,
                    "type": CHILD_TYPES[row["parameters"][2]],
                    "birth_ray_height": BEAR_GROUND_RAY_HEIGHT,
                    **({"patrol": True} if route else {}),
                    **({"departure_vehicle": DELIVERY_VANS[row["index"]]}
                       if key == "newyk_l2" and row["index"] in DELIVERY_VANS else {}),
                })
                continue
            allocator_bounds = chameleons or gronda
            start = 0.5 if allocator_bounds else (4.0 if armadillos else BEAR_GROUND_RAY_HEIGHT)
            hit, point, normal, section = world_trace(
                mesh, world, (x, native.f32(y + start), z),
                (x, native.f32(y + start - 100 if allocator_bounds else y - 100), z), 0xe700)
            matrix = list(row["matrix"])
            if armadillos or allocator_bounds:
                if hit:
                    matrix[12:15] = [native.f32(value + unit * native.fl(0x594500)) for value, unit in zip(point, normal)]
                    if allocator_bounds:
                        matrix[13] = native.f32(matrix[13] + 0.5)
            else:
                matrix[13] = native.f32(point[1] + native.fl(0x5944B0))
            if shrimp and row["flags"] & 1:
                parent = scene["placements"][row["parent"]]
                if parent["actor_type"] != 0xdf05:
                    raise ValueError(f"Jump-out shrimp {row['id']} must reference a compact DF05")
            if patrols or crocodiles and row["flags"] & 4:
                validate_route(row, scene["placements"])
            placements.append({
                "source_id": row["id"], "source_index": row["index"],
                "actor_type": row["actor_type"], "parent_id": row["parent_key"],
                **({"source_flags": row["flags"], "patrol": crocodiles and bool(row["flags"] & 4)}
                   if crocodiles or peacocks or armadillos or chameleons or shrimp or gronda else {}),
                "matrix": matrix, "ground_hit": bool(hit), "ground_section": section,
            })
        write_json(output / f"{key}.json", {
            "format": "prototype.bear_generators.v1" if generators else "prototype.ordinary_enemies.v1",
            "key": key, "sha256": digest,
            "profiles": profiles, "placements": placements,
        })
        maps.append({"key": key, "actors": len(placements)})
    if level is not None:
        if not maps:
            raise ValueError(f"No exportable enemy placements in {level}")
        previous = read_json(output / "manifest.json")
        maps = sorted([row for row in previous["maps"] if row["key"] != level] + maps, key=lambda row: row["key"])
        models = previous["models"] | models
    write_json(output / "manifest.json", {
        "format": "prototype.ordinary_enemy_manifest.v1", "maps": maps, "models": models,
        "scope": "loader-admitted 0186 children with verified placement variants" if generators
        else "verified flag-2 City patrols and source rig lookups" if patrols
        else "A957 standard placements and confirmed patrol, supported-idle and Cape Canardo variants" if crocodiles
        else "FC52 standard placements and source-confirmed high flags" if peacocks
        else "96F2 standard and completed-bit constructor variants" if armadillos
        else "B478 constructor-supported placements and The Bad Place completed-bit variant" if chameleons
        else "95DF placed shrimp including the two confirmed Jungle DF05 targets" if shrimp
        else "698A placed Gronda including only constructor flags zero and one" if gronda
        else "authored flags-zero C258/E11D/7327 and source rig lookups",
    })
    print(f"{sum(row['actors'] for row in maps)} {mode} in {len(maps)} maps; {len(models)} SKLs")


def validate_route(actor, placements):
    index = actor["parent"]
    if index is None:
        raise ValueError(f"No parent waypoint for patrol {actor['id']}")
    seen = set()
    while index is not None and index not in seen and index != actor["index"]:
        seen.add(index)
        waypoint = placements[index]
        if waypoint["actor_type"] != 0xDF05:
            raise ValueError(f"Unexpected patrol receiver {waypoint['id']} for {actor['id']}")
        index = waypoint["parent"]


def read_generator_scope(source):
    registry = read_json(source / "reversed-game/reports/readiness-registry.json")
    return {Path(row["source_file"]).stem.lower(): set(row["implementation"]["covered_apos"])
            for row in registry["map_variants"] if row["family_id"] == "family.0186" and row["id"].startswith("level.")
            and "covered_apos" in row["implementation"]}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", required=True, type=Path)
    parser.add_argument("--game-dir", required=True, type=Path)
    parser.add_argument("--generated", type=Path, default=PROJECT / "generated")
    parser.add_argument("--level", help="Update one level in an existing generated catalog")
    modes = parser.add_mutually_exclusive_group()
    for mode in ("patrols", "generators", "crocodiles", "peacocks", "armadillos", "chameleons", "shrimp", "gronda"):
        modes.add_argument(f"--{mode}", dest="mode", action="store_const", const=mode)
    parser.set_defaults(mode="enemies")
    args = parser.parse_args()
    source = args.source_project.resolve(strict=True)
    if args.generated.resolve().is_relative_to(source):
        parser.error("output must be outside the source project")
    export(source, args.game_dir.resolve(strict=True), args.generated, args.mode, args.level)


if __name__ == "__main__":
    main()
