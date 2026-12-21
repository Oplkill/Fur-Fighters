#!/usr/bin/env python3
"""Convert placed water surfaces and swimmer animation mappings to editor inputs."""

import argparse
import hashlib
import json
from pathlib import Path
import struct
import sys


PROJECT = Path(__file__).resolve().parents[1]
ASSETS = PROJECT / "generated"


def read_object(path):
    return json.loads(path.read_text(encoding="utf-8"))


def export(source, selected_level=None):
    sys.path[:0] = [str(source / "reversed-game/tools"), str(source / "prototype")]
    from ffdeep import read_apos, read_pgms, placement_parameters
    from ffbinding import placement_depths, runtime_placement
    from ffplayer_animation import executable_reader
    from fftool import read_lpc, read_tdb
    from ffwater import actor_spec
    from native_materials import decode_texture
    from village_ocean_assets import ocean_records

    game = source / "orig_game/Fur Fighters"
    levels = {p.stem.casefold(): p for p in (game / "Levels").iterdir() if p.suffix.casefold() == ".lpc"}
    table = executable_reader((game / "furfighters.exe").read_bytes())
    bank = read_tdb((game / "texdb.tdb").read_bytes())
    name_of = lambda header: header[4:36].split(b"\0", 1)[0].decode("cp1252").casefold()
    bank_textures = {name_of(header): payload for header, payload in bank.textures}
    destination = ASSETS / "water"
    destination.mkdir(exist_ok=True)
    catalog_path = destination / "catalog.json"
    catalog = {"format": "prototype.water.v1", "levels": {}, "ocean": {}, "currents": {},
               "profiles": [], "deferred": {}}
    if selected_level is not None:
        catalog = read_object(catalog_path)
        for group in ("levels", "ocean", "currents", "deferred"):
            catalog[group].pop(selected_level, None)
    else:
        for row in read_object(ASSETS / "player/manifest.json")["players"]:
            profile = row["character_index"]
            character = read_object((ASSETS / "player" / row["path"]).with_suffix(".json"))
            clips = {clip["source_index"]: clip["animation_names"][0] for clip in character["clips"]}
            swimmer = [clips[struct.unpack("<I", table(address + profile * 120, 4))[0]]
                       for address in (0x5A7E74, 0x5A7E80, 0x5A7E78, 0x5A7EAC)]
            bounds = character["source_bounds"]
            catalog["profiles"].append({"id": profile, "probe_height": 0.5 + (bounds[2] + bounds[3]) * 0.5,
                                        "bounds_height": bounds[3] - bounds[2], "clips": swimmer})

    available = sorted({path.stem for folder in ("levels", "arenas")
                        for path in (PROJECT / "scenes" / folder).glob("*.tscn")})
    if selected_level is not None and selected_level not in available:
        raise ValueError(f"No level scene for {selected_level}")
    for key in [selected_level] if selected_level is not None else available:
        scene = read_object(ASSETS / key / "scene.json")
        if not any(row["actor_type"] == 0x8B1F for row in scene["placements"]):
            continue
        raw = levels[key].read_bytes()
        if hashlib.sha256(raw).hexdigest() != scene["source"]["sha256"]:
            raise ValueError(f"Water source revision differs from {key}")
        blocks = {tag: (block, count) for tag, count, block in read_lpc(raw)}
        rows = read_apos(*blocks[b"APOS"])
        depths = placement_depths(rows)
        textures = read_pgms(blocks[b"PGMS"][0]).textures
        chain = ocean_records(key, rows)
        moving_ids = set()
        if chain:
            ocean = [scene["placements"][row["index"]] for row in (chain["oscillator"], chain["constraint"])]
            moving_ids = {row["index"] for row in chain.get("waters", [chain["water"]])}
            catalog["ocean"][key] = {
                "orbit_pose": ocean[0]["matrix"], "radius": ocean[0]["parameters"][0] / 128,
                "period": ocean[0]["parameters"][1], "constraint_pose": ocean[1]["matrix"],
                "axis_flags": ocean[1]["flags"],
                "geometry": [f'dynamic_{scene["placements"][row["index"]]["parameters"][0]:04d}'
                             for row in chain["geometry"]],
            }
        if key == "homew_hb":
            currents = [row for row in scene["placements"] if row["actor_type"] == 0x8A97]
            if [row["index"] for row in currents] != list(range(139, 144)) or any(
                    row["flags"] != 1 or row["parent"] is not None for row in currents):
                raise ValueError("Unsupported Village current actors")
            catalog["currents"][key] = [{"id": row["id"], "matrix": row["matrix"],
                                         "size": [value / 128 for value in row["parameters"][:3]],
                                         "strength": row["parameters"][3] / 128 * 0.06}
                                        for row in currents]
        records = []
        for row in rows:
            if row["actor_type"] != 0x8B1F:
                continue
            index = row["index"]
            actor = scene["placements"][index]
            pool = key == "newyk_l1" and (index, row["parent"]) == (12, 74)
            attachment = pool or (key == "angkr_l2" and (index, row["parent"]) == (220, 221))
            if row["parent"] is not None and index not in moving_ids and not attachment:
                catalog["deferred"].setdefault(key, []).append(actor["id"])
                continue
            flags = placement_parameters(row)["flags"]
            surface = actor_spec(runtime_placement(row, depths[index]), index + 1)
            texture = None
            if not flags & 0x200:
                header, data = textures[surface["texture"]]
                image = decode_texture(header, bank_textures.get(name_of(header), data))
                image_path = destination / key / f'{actor["id"]}.png'
                image_path.parent.mkdir(exist_ok=True)
                image.save(image_path)
                texture = "res://" + image_path.relative_to(PROJECT).as_posix()
            records.append({"id": actor["id"], "matrix": surface["matrix"], "size": surface["dimensions"][:2],
                            "tag": surface["tag"], "flags": flags, "texture": texture,
                            "moving": index in moving_ids})
            if attachment:
                records[-1]["parent_id"] = scene["placements"][row["parent"]]["id"]
            if pool:
                # The four pool sockets sit at y=143.68. The city below shares
                # this footprint, so bound the column to the actual pool floor.
                records[-1]["bottom_y"] = 143.0
        if records:
            catalog["levels"][key] = records

    catalog_path.write_text(json.dumps(catalog, indent=2) + "\n", encoding="utf-8")
    print(f"{sum(map(len, catalog['levels'].values()))} water areas, "
          f"{sum(map(len, catalog['deferred'].values()))} moving parent branches deferred")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    parser.add_argument("--level")
    arguments = parser.parse_args()
    export(arguments.source_project, arguments.level)
