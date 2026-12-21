#!/usr/bin/env python3
"""Convert authoritative pooled equipment/health placements into editable-row inputs."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import struct
import sys

from asset_pipeline.source_scene_mode import PLAYABLE_MODES

PROJECT = Path(__file__).resolve().parents[1]
STATIC_ONLY = {"homew_l1", "homew_hb", "newyk_l1"}
POWERUPS = (19, 20, 21)
WEAPON_IDS = [1, 4, 5, 2, 3, 6, 7, 8, 9, 10, 11, 12, 13, 14]
WEAPON_GRANTS = [0, 1, 1, 2, 2, 6, 6, 3, 3, 4, 4, 5, 7, 7]


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def write_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    staging = path.with_suffix(".tmp")
    staging.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    staging.replace(path)


def archived_positions(reports):
    result = {}
    for path in sorted(reports.glob("*pickup-positions.json")):
        data = read_json(path)
        for level in data.get("maps", [data]):
            if not level.get("level_sha256") or not level.get("records"):
                raise ValueError(f"Missing pickup report provenance in {path}")
            key = (level["level"], level["level_sha256"])
            if key in result:
                raise ValueError(f"Duplicate report for {key}")
            result[key] = (path.name, {row["index"]: row for row in level["records"]})
    return result


def export(source, game, generated, powerups_only=False, helpers_only=False):
    sys.path.insert(0, str(source / "reversed-game/tools"))
    import ffpickups as picks
    from ffplayer_animation import executable_reader
    from ffdeep import read_ground_scene, read_pgms
    from fftool import read_lpc

    reports = source / "reversed-game/reports"
    positions = archived_positions(reports)
    executable = (game / "furfighters.exe").read_bytes()
    definitions = picks.types(executable)
    models = {
        row["source_path"].casefold(): "res://generated/models/" + row["file"]
        for row in read_json(generated / "models/manifest.json")["models"]
    }
    samples = {
        row["index"]: "res://generated/audio/" + row["path"]
        for row in read_json(generated / "audio/manifest.json")["banks"]["furfighters"]["samples"]
    }
    navigation = read_json(generated / "navigation.json")["levels"]
    files = {p.stem.casefold(): p for p in (game / "Levels").iterdir() if p.suffix.casefold() == ".lpc"}
    settings = dict(
        (match[1], int(match[2])) for line in (game / "settings.txt").read_text().splitlines()
        if (match := re.fullmatch(r"\s*\[([^]]+)\]\s*=\s*(-?\d+)\s*", line))
    )
    levels = []
    for key, navigation_row in navigation.items():
        if navigation_row.get("scene_mode") not in PLAYABLE_MODES:
            continue
        path = files.get(key)
        if path is None or not (generated / key / "scene.json").exists():
            continue
        raw = path.read_bytes()
        digest = hashlib.sha256(raw).hexdigest()
        manifest_hash = read_json(generated / key / "scene.json")["source"]["sha256"]
        if digest != manifest_hash:
            raise ValueError(f"Asset revision mismatch for {key}")
        record_path, observed = positions.get((key, digest), ("", {}))
        supplied = (19,) if helpers_only else POWERUPS if powerups_only else range(1, 36)
        source_rows = [row for row in picks.placements(path, definitions, include_other=True) if row["pickup_id"] in supplied]
        target = generated / "pickups" / f"{key}.json"
        existing = read_json(target) if (powerups_only or helpers_only) and target.is_file() else None
        if existing and existing["sha256"] != digest:
            raise ValueError(f"Previous pickups do not match {key}")
        if helpers_only and not source_rows and existing:
            previous = existing["items"]
            levels.append({"key": key, "items": len(previous), "recorded": sum(row["source_ground"] != "traced_e700" for row in previous)})
            continue
        mesh = None
        world = None
        items = []
        for row in source_rows:
            if row["index"] in observed:
                recorded = observed[row["index"]]
                grounded = recorded["position"]
                ground_source = record_path
                support = recorded.get("dynamic_section", recorded.get("reader_dynamic_section", -1))
            else:
                if mesh is None:
                    geometry = next(block for tag, _, block in read_lpc(raw) if tag == b"PGMS")
                    mesh = read_pgms(geometry)
                    world = read_ground_scene(mesh.tail)
                grounded, support = ground(picks, mesh, world, row["position"], key not in STATIC_ONLY)
                ground_source = "traced_e700"
            pickup_id = row["pickup_id"]
            key_path = "models/" + row["model_key"].casefold().replace(".r2", ".pml")
            record = {
                "source_id": f"apos_{row['index']:04d}",
                "actor_type": row["actor_type"],
                "pool_ordinal": row["pool_ordinal"],
                "pickup_id": pickup_id,
                "flags": 7,
                "position": grounded,
                "authored_position": row["position"],
                "source_ground": ground_source,
                "source_ground_section": support,
                "model_scene": models[key_path],
            }
            if pickup_id in range(5, 19):
                record["weapon_id"] = WEAPON_IDS[pickup_id - 5]
                record["weapon_grant_slot"] = WEAPON_GRANTS[pickup_id - 5]
            items.append(record)
        if existing:
            items.extend(item for item in existing["items"] if item["pickup_id"] not in supplied)
            items.sort(key=lambda item: item["pool_ordinal"])
        data = {"format": "prototype.equipment.v1", "level": key, "sha256": digest, "items": items}
        write_json(target, data)
        levels.append({"key": key, "items": len(items), "recorded": sum(item["source_ground"] != "traced_e700" for item in items)})
    write_json(generated / "pickups/manifest.json", {
        "format": "prototype.equipment_manifest.v1",
        "health_grants": [settings.get("Health Amount", 2), settings.get("Big Health Amount", 25)],
        "samples": {str(idx): samples[idx] for idx in (0x30, 0x31, 0x33, 0x59, 0x5A, 0x68, 0x70)},
        "levels": levels,
    })
    if not helpers_only:
        export_disguise_rig(executable_reader(executable), generated)
    print(f"{len(levels)} levels, {sum(row['items'] for row in levels)} equipment and health placements; "
          f"{sum(row['recorded'] for row in levels)} retained grounding records")


def export_disguise_rig(read, generated):
    rig = []
    for i in range(6):
        bone, = struct.unpack("<I", read(0x5A7794 + i * 16, 4))
        rotation = struct.unpack("<3f", read(0x5A76D0 + i * 16, 12))
        lighting = struct.unpack("<4f", read(0x5A7730 + i * 16, 16))
        rig.append({"bone": bone, "rotation": rotation, "offset": lighting[:3], "scale": lighting[3]})
    constants = (0x5947E0, 0x594994, 0x594508, 0x5949F4, 0x5949F8, 0x5944B0, 0x594564)
    values = [struct.unpack("<f", read(address, 4))[0] for address in constants]
    write_json(generated / "powerups" / "disguise.json",
               {"rigs": rig, "warning": values[0], "frequency": values[1:4], "amplitude": values[4:]})


def ground(picks, mesh, world, authored, use_dynamic):
    x, y, z = authored
    y = picks.f32(y + 0.5)
    offset = picks.f32(0.1)
    begin = (x, y, z)
    end = (picks.f32(x + offset), picks.f32(y - 10), picks.f32(z + offset))
    _, hit, _ = picks.static_world_trace(mesh, world, begin, end, 0xe700, endpoint_pass=False)
    section_index = -1
    if use_dynamic:
        direction, distance = picks.normalize(picks.sub(hit, begin))
        for i, section in enumerate(mesh.dynamic_sections):
            if section.collision:
                flags, step, _ = picks.dynamic_section(section, begin, direction, distance, 0xe700)
                if flags:
                    distance, section_index = step, i
        hit = picks.add_scaled(begin, direction, distance)
    return [picks.f32(hit[0] - offset), picks.f32(hit[1] + 0.9), picks.f32(hit[2] - offset)], section_index


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", type=Path, required=True)
    parser.add_argument("--game-dir", type=Path, required=True)
    parser.add_argument("--generated", type=Path, default=PROJECT / "generated")
    update = parser.add_mutually_exclusive_group()
    update.add_argument("--powerups", action="store_true")
    update.add_argument("--helpers", action="store_true", help="Only refresh existing effect-19 pickups.")
    args = parser.parse_args()
    source = args.source_project.resolve(strict=True)
    if args.generated.resolve().is_relative_to(source):
        parser.error("output must be outside the source project")
    export(source, args.game_dir.resolve(strict=True), args.generated, args.powerups, args.helpers)


if __name__ == "__main__":
    main()
