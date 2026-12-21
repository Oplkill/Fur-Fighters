"""Index published scenes and preserve source-bound navigation evidence."""

import hashlib
import json
import os
from pathlib import Path
from tempfile import NamedTemporaryFile

from gltf import write_json


def replace_json(path, document):
    with NamedTemporaryFile(prefix=f".{path.stem}-", suffix=".json", dir=path.parent, delete=False) as handle:
        staging = Path(handle.name)
    try:
        write_json(staging, document)
        staging.replace(path)
    finally:
        staging.unlink(missing_ok=True)


def navigation_record(source):
    exits = []
    for route in source["exits"]:
        destination = route.get("destination")
        exits.append({
            "placement_id": f"apos_{route['index']:04d}",
            "index": route["index"],
            "source_type": route["type"],
            "destination_key": destination["name"].casefold() if destination else None,
            "destination_level_id": destination["index"] if destination else None,
            "destination_file_present": route["destination_file_present"],
            "source_matrix": route["matrix"],
            "matrix": route.get("initial_matrix_from_native_formula", route["matrix"]),
            "local_bounds": route["local_bounds"],
            "active": route["initial_state"] == 1,
            "contact": route["approach_mode"] == "oriented portal volume",
            "conditions": route["conditions"],
            "flags": route["flags"],
            "parent_record": route.get("parent_record"),
            "incoming_scripts": route["incoming_scripts"],
            "geometry_status": route.get("geometry_status"),
        })
    return {
        "source_sha256": source["sha256"],
        "source_path": source["file"],
        "level_id": source["level"]["index"] if source["level"] else None,
        "scene_mode": source["scene_mode"],
        "settings": source["settings"],
        "exits": exits,
        "starting_definition": source["starting_definition"],
        "character_changers": source["character_changers"],
        "initial_script_controllers": source["initial_script_controllers"],
    }


def index_output(root, source_project, localization_manifest):
    if not root.is_dir():
        raise ValueError("No prototype data was published")
    map_files = list(root.glob("*/scene.json"))
    entries = {}
    for published in sorted(map_files):
        scene = json.loads(published.read_text(encoding="utf-8"))
        key = scene["level_key"]
        directory = published.parent.relative_to(root)
        entries[key] = {
            "scene": published.relative_to(root).as_posix(),
            "geometry": (directory / "level.gltf").as_posix(),
            "collision": (directory / "collision.json").as_posix(),
            "source_sha256": scene["source"]["sha256"],
            "source_path": scene["source"]["path"],
            "stats": scene["stats"],
        }

    source_path = source_project / "reversed-game/reports/level-navigation.json"
    source_bytes = source_path.read_bytes()
    navigation = {}
    unresolved = {}
    for item in json.loads(source_bytes)["levels"]:
        name = Path(item["file"])
        if name.parts[0].casefold() != "levels":
            continue
        key = name.stem.casefold()
        if key not in entries:
            continue
        if entries[key]["source_sha256"] != item["sha256"]:
            unresolved[key] = "Published map differs from the navigation evidence fingerprint."
            continue
        navigation[key] = navigation_record(item)

    cinematic_path = source_project / "reversed-game/reports/cinematic-inventory.json"
    cinematics = json.loads(cinematic_path.read_text(encoding="utf-8"))
    by_level = {value["level_id"]: value for value in navigation.values() if value["level_id"] is not None}
    for intro in cinematics["separate_maps"]:
        intro_key = Path(intro["file"]).stem.casefold()
        for caller in intro["entries"]:
            continuation = caller.get("continuation", [])
            if caller.get("caller") != "00468FB7" or len(continuation) != 2 or continuation[0] != 4:
                continue
            target = by_level.get(continuation[1])
            if target is None:
                continue
            if target.get("intro_key", intro_key) != intro_key:
                raise ValueError(f"Conflicting intro sources for level {continuation[1]}")
            target["intro_key"] = intro_key
            target["intro_source_sha256"] = intro["sha256"]
            target["intro_available"] = entries.get(intro_key, {}).get("source_sha256") == intro["sha256"]
            target["intro_rule"] = "first_unvisited_hub"

    replace_json(root / "navigation.json", {
        "format": "prototype.navigation.v1",
        "evidence_sha256": hashlib.sha256(source_bytes).hexdigest(),
        "startup_level": "homew_l1",
        "levels": navigation,
        "unresolved": unresolved,
    })
    media = {
        key: f"{key}/manifest.json"
        for key in ("player", "models", "skeletons", "audio")
        if (root / key / "manifest.json").is_file()
    }
    if localization_manifest.is_file():
        media["localization"] = Path(os.path.relpath(localization_manifest, root)).as_posix()
    replace_json(root / "manifest.json", {
        "format": "prototype.manifest.v1",
        "startup_level": "homew_l1",
        "navigation": "navigation.json",
        "levels": entries,
        **media,
    })
