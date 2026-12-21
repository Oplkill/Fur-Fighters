#!/usr/bin/env python3
"""Stage only the imported dependencies of the native Godot levels being checked/exported."""

import argparse
from fnmatch import fnmatchcase
import json
import posixpath
from pathlib import Path
import re
from shutil import copy2, copytree
from urllib.parse import unquote, urlsplit

from asset_pipeline.source_scene_mode import CAMPAIGN_MODES

PROJECT = Path(__file__).resolve().parents[1]
ASSETS = Path("generated")
NATIVE_LEVELS = Path("scenes/levels")
NATIVE_ARENAS = Path("scenes/arenas")
PILOT_LEVELS = {"homew_l1", "homew_hb"}
RESOURCE_PATH = re.compile(r'^\[ext_resource\s+[^\n]*?\bpath="res://([^"\n]+)"', re.MULTILINE)
SCRIPT_PRELOAD = re.compile(r'\bpreload\(\s*"res://([^"\n]+)"\s*\)')
RUNTIME_JSON = re.compile(r'"res://([^"%\n]+\.json)"')
CINEMATICS = {
    "homew_cs": (("home_dawn", "damsky1"), ("dialog1", "roofuspeech", "jletspeech", "changspeech",
                                          "ricospeech", "bungalowspeech", "tweekspeech", "viggospeech")),
    "newyk_cs": (("nysky2",), ("dialog1", "viggospeech", "birdiespeech", "bearspeech")),
    "dam_cs": (("damsky2", "damsky1"), ("dialog1", "viggospeech", "beaverspeech")),
    "dino_cs": (("dinosky", "dinosky2", "dinosky3"), ("dialog1", "viggospeech", "birdiespeech")),
    "angkr_cs": (("angkorsky3", "angkorsky2"), ("dialog1", "viggospeech", "birdiespeech", "bearspeech", "winniespeech")),
    "homew_bs": (("home_dawn", "damsky1"), ("dialog1", "roofuspeech", "jletspeech", "changspeech",
                                          "ricospeech", "viggospeech", "winniespeech")),
}
BOSSES = {
    "newyk_bs": (("mt_fball",), ("dialog1", "tweekspeech", "bristolspeech")),
    "dam_bs": ((), ("dialog1", "ricospeech", "juanitaspeech")),
    "space_bs": (("bearitems-claudome",), ("dialog1", "jletspeech", "claudespeech")),
    "dino_bs": (("pickups-shell",), ("dialog1", "bungalowspeech", "esmereldaspeech")),
    "angkr_bs": ((), ("dialog1", "roofuspeech", "changspeech", "winniespeech")),
    "final_bs": (
        ("valveoff", "valveon"),
        ("dialog1", "viggospeech", "roofuspeech", "jletspeech", "bungalowspeech",
         "tweekspeech", "ricospeech", "changspeech", "bristolspeech"),
    ),
}


def stage_native_resources(destination, copy):
    """Include native scene and script dependencies kept outside the project folders."""
    pending = list((destination / "scenes").rglob("*.tscn"))
    pending.extend((destination / "scripts").rglob("*.gd"))
    seen = set()
    metadata = set()
    while pending:
        scene = pending.pop()
        if scene.suffix == ".gltf":
            data = json.loads(scene.read_text(encoding="utf-8"))
            parent = scene.parent.relative_to(destination).as_posix()
            uris = []
            for item in data.get("buffers", []) + data.get("images", []):
                uri = item.get("uri", "")
                if not uri or uri.startswith("data:"):
                    continue
                parts = urlsplit(uri)
                relative = unquote(parts.path)
                if parts.scheme or parts.netloc or parts.query or parts.fragment or relative.startswith("/"):
                    raise ValueError(f"Invalid external glTF resource: {uri}")
                uris.append(posixpath.normpath(posixpath.join(parent, relative)))
        else:
            serialized = scene.read_text(encoding="utf-8")
            uris = (SCRIPT_PRELOAD if scene.suffix == ".gd" else RESOURCE_PATH).findall(serialized)
            for uri in RUNTIME_JSON.findall(serialized):
                path = Path(uri)
                if path.is_relative_to(ASSETS) and ".." not in path.parts and (PROJECT / path).is_file():
                    metadata.add(uri)
                    uris.append(uri)
        for uri in uris:
            path = Path(uri)
            if path.is_absolute() or ".." in path.parts:
                raise ValueError(f"Invalid scene resource path: {uri}")
            if path in seen:
                continue
            seen.add(path)
            target = destination / path
            if not target.exists():
                copy(path)
                for suffix in (".uid", ".import"):
                    sidecar = Path(uri + suffix)
                    if (PROJECT / sidecar).is_file():
                        copy(sidecar)
            if target.suffix in {".tscn", ".tres", ".gltf", ".gd"}:
                pending.append(target)
    return metadata


def include_runtime_metadata(destination, metadata):
    """Keep direct FileAccess resources available in both standalone exports."""
    preset = destination / "export_presets.cfg"
    lines = []
    for line in preset.read_text(encoding="utf-8").splitlines():
        if line.startswith('include_filter="'):
            filters = line[len('include_filter="'):-1].split(",")
            missing = [file for file in sorted(metadata) if not any(fnmatchcase(file, pattern) for pattern in filters)]
            line = 'include_filter="' + ",".join([*filters, *missing]) + '"'
        lines.append(line)
    preset.write_text("\n".join(lines) + "\n", encoding="utf-8")


def stage(destination, fresh_levels, all_playable):
    destination.mkdir(parents=True, exist_ok=True)

    def copy(relative):
        source = PROJECT / relative
        target = destination / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        if source.is_dir():
            copytree(source, target, dirs_exist_ok=True)
        else:
            copy2(source, target)

    for path in ("project.godot", "default_bus_layout.tres", "export_presets.cfg", "addons", "scripts", "scenes", "localization",
                 "tools/build_level.gd", "tools/scene_records.gd", "tools/collision_scene.gd",
                 "tools/build_pickup_scenes.gd", "tools/build_actor_scenes.gd",
                 "tools/build_water_scenes.gd", "tools/build_probe_scenes.gd",
                 "tools/build_rescue_scenes.gd", "tools/build_arena_scenes.gd", "tools/check_start.gd",
                 "tools/asset_pipeline/changer_frame_import.gd", "tools/asset_pipeline/player_animation_import.gd",
                 "tools/asset_pipeline/ground_blend_import.gd", "tools/asset_pipeline/pgms_static_batch.gd",
                 "tools/asset_pipeline/hms_hangar_occlusion.gd"):
        copy(Path(path))
    keys = {scene.stem for scene in (PROJECT / NATIVE_LEVELS).glob("*.tscn")} | PILOT_LEVELS
    keys.update(scene.stem for scene in (PROJECT / NATIVE_ARENAS).glob("*.tscn"))
    if all_playable:
        navigation = json.loads((PROJECT / ASSETS / "navigation.json").read_text(encoding="utf-8"))
        keys |= {key for key, level in navigation["levels"].items()
                 if level.get("scene_mode") in CAMPAIGN_MODES
                 and (PROJECT / ASSETS / key / "scene.json").is_file()}
    for key in sorted(keys):
        if (PROJECT / ASSETS / key).is_dir():
            copy(ASSETS / key)
    copy(ASSETS / "player")
    copy(ASSETS / "hud")
    copy(ASSETS / "replays")
    copy(ASSETS / "audio/samples/furfighters/sample_0062.wav")
    if (PROJECT / ASSETS / "powerups/disguise.json").is_file():
        copy(ASSETS / "powerups")
        copy(ASSETS / "models/bearbox")
        for sample in (51, 89, 90, 112):
            copy(ASSETS / f"audio/samples/furfighters/sample_{sample:04d}.wav")
    if any((PROJECT / ASSETS / key / "tokens.json").is_file() for key in keys):
        copy(ASSETS / "models/pickups-token")
    dependencies = set()

    def include_asset(uri):
        if not uri:
            return
        path = Path(uri.removeprefix("res://"))
        if not uri.startswith("res://") or not path.is_relative_to(ASSETS) or ".." in path.parts:
            raise ValueError(f"Invalid gameplay asset path: {uri}")
        dependencies.add(path.parent if path.suffix == ".glb" else path)

    arsenal_path = ASSETS / "combat/arsenal.json"
    if (PROJECT / arsenal_path).is_file():
        copy(ASSETS / "combat")
        arsenal = json.loads((PROJECT / arsenal_path).read_text(encoding="utf-8"))
        for weapon in arsenal["weapons"]:
            for field in ("model_scene", "sound_file"):
                include_asset(weapon.get(field, ""))
        for uri in arsenal.get("projectile_models", []):
            include_asset(uri)
        for uri in arsenal.get("flight_sounds", {}).values():
            include_asset(uri)
        for profile in arsenal["characters"]:
            include_asset(profile.get("melee", {}).get("sound_file", ""))
        for directory in ("enemies", "patrols", "generators", "crocodiles", "peacocks", "armadillos",
                          "chameleons", "shrimp", "gronda", "foxes", "fox_generators", "viggo_clones"):
            enemy_data = ASSETS / "combat" / directory
            if not (PROJECT / enemy_data / "manifest.json").is_file():
                continue
            manifest = json.loads((PROJECT / enemy_data / "manifest.json").read_text(encoding="utf-8"))
            for record in manifest["maps"]:
                if record["key"] in keys:
                    data = json.loads((PROJECT / enemy_data / f'{record["key"]}.json').read_text(encoding="utf-8"))
                    for profile in data["profiles"].values():
                        for field in ("hat_scene", "weapon_scene"):
                            include_asset(profile.get(field, ""))
        # Shared Effects cues used by damage, jumping, and hostile fire.
        for index in (2, 5, 6, 10, 13, 14, 17, 20, 21, 25, 29, 30, 33, 36, 37, 41, 45, 46, 50, 70, 78):
            copy(ASSETS / f"audio/samples/furfighters/sample_{index:04d}.wav")
        copy(ASSETS / "audio/samples/space_bs/sample_0016.wav")
        copy(ASSETS / "audio/samples/space_bs/sample_0017.wav")
        copy(ASSETS / "audio/samples/space_bs/sample_0018.wav")
        copy(ASSETS / "models/flame/flame_flame.png")
        enemy_audio = ASSETS / "combat/enemy_audio.json"
        if (PROJECT / enemy_audio).is_file():
            audio = json.loads((PROJECT / enemy_audio).read_text(encoding="utf-8"))
            for section in ("cues", "idle"):
                for entry in audio.get(section, {}).values():
                    for uri in entry:
                        include_asset(uri)
        training_data = ASSETS / "combat/training/homew_l1.json"
        if (PROJECT / training_data).is_file():
            training = json.loads((PROJECT / training_data).read_text(encoding="utf-8"))
            include_asset(training["model"])
            for uri in training["sounds"].values():
                include_asset(uri)
    character_data = ASSETS / "characters"
    if (PROJECT / character_data / "catalog.json").is_file():
        copy(character_data)
        roster = json.loads((PROJECT / character_data / "catalog.json").read_text(encoding="utf-8"))
        for field in ("shell", "frame", "expansion"):
            include_asset(roster[field])
        for profile in roster["profiles"]:
            include_asset(profile["portrait"])
    if (PROJECT / ASSETS / "water").is_dir():
        copy(ASSETS / "water")
    quests = ASSETS / "quests/catalog.json"
    if (PROJECT / quests).is_file():
        copy(quests)
        records = json.loads((PROJECT / quests).read_text(encoding="utf-8"))["maps"]
        for key in keys:
            for record in records.get(key, []):
                include_asset(record["model"])
    if (PROJECT / "scenes/machinery/newyk_l1.tscn").is_file():
        include_asset("res://generated/audio/samples/furfighters/sample_0070.wav")
    if (PROJECT / "scenes/minigames/newyk_l2_basketball.tscn").is_file():
        copy(ASSETS / "models/balls-basketball")
        for bank in ("newyk_l2", "dialog1", "birdiespeech"):
            copy(ASSETS / "audio/samples" / bank)
    if (PROJECT / ASSETS / "rescues").is_dir():
        copy(ASSETS / "rescues")
        copy(ASSETS / "models/rubble")
        copy(ASSETS / "audio/samples/furfighters/sample_0026.wav")
        rescue = json.loads((PROJECT / ASSETS / "rescues/catalog.json").read_text(encoding="utf-8")).get("audio", {})
        for field in ("begin", "lift_start", "lift_loop", "reaction_space"):
            include_asset(rescue.get(field, ""))
        for group in ("departure", "reaction", "waiting", "hit"):
            for uri in rescue.get(group, []):
                include_asset(uri)
    pickup_data = ASSETS / "pickups"
    if (PROJECT / pickup_data / "manifest.json").is_file():
        copy(pickup_data)
        manifest = json.loads((PROJECT / pickup_data / "manifest.json").read_text(encoding="utf-8"))
        for uri in manifest["samples"].values():
            include_asset(uri)
        for level in manifest["levels"]:
            key = level["key"]
            if key in keys:
                data = json.loads((PROJECT / pickup_data / f"{key}.json").read_text(encoding="utf-8"))
                for item in data["items"]:
                    include_asset(item["model_scene"])
    for path in sorted(dependencies):
        copy(path)
    copy(ASSETS / "navigation.json")
    audio_manifest = ASSETS / "audio/manifest.json"
    copy(audio_manifest)
    for key in sorted(keys):
        bank = ASSETS / "audio/samples" / key
        if (PROJECT / bank).is_dir():
            copy(bank)
    copy(ASSETS / "audio/samples/furfighters/sample_0000.wav")
    music = json.loads((PROJECT / audio_manifest).read_text(encoding="utf-8"))["level_music"]
    tracks = set()
    for key in keys:
        for slot in music.get(key, {}).get("character_slots", []):
            path = slot.get("exported")
            if path:
                track = Path(path)
                if track.parent != Path("music") or track.suffix != ".ogg":
                    raise ValueError(f"Invalid music path: {path}")
                tracks.add(track)
    for path in sorted(tracks):
        copy(ASSETS / "audio" / path)
    cinematic_scenes = PROJECT / "scenes/cinematics"
    movies = {key for key in CINEMATICS if (cinematic_scenes / f"{key}.tscn").is_file()}
    if movies or (PROJECT / ASSETS / "rescues/catalog.json").is_file():
        copy(ASSETS / "skeletons")
    skies = set()
    banks = set()
    for key in sorted(movies):
        copy(ASSETS / key)
        sky_models, dialogue_banks = CINEMATICS[key]
        skies.update(sky_models)
        banks.update((key, *dialogue_banks))
    for name in sorted(skies):
        copy(ASSETS / f"models/skys-{name}")
    for bank in sorted(banks):
        copy(ASSETS / "audio/samples" / bank)
    if movies & {"homew_bs", "angkr_cs"}:
        copy(ASSETS / "audio/samples/furfighters/sample_0000.wav")
    if "homew_bs" in movies:
        for index in (63, 120):
            copy(ASSETS / f"audio/samples/furfighters/sample_{index:04d}.wav")
        for track in ("homeworld", "amb_seagulls"):
            copy(ASSETS / f"audio/music/{track}.ogg")
    if (PROJECT / "scenes/village_presentation.tscn").is_file():
        for bank in ("homew_hb", "dialog1", "beaverspeech", "birdiespeech", "duckspeech", "beetlespeech",
                     "bristolspeech", "gwynethspeech", "juanitaspeech", "claudespeech", "esmereldaspeech",
                     "winniespeech", "maispeech"):
            copy(ASSETS / "audio/samples" / bank)
    if (PROJECT / "scripts/museum").is_dir():
        for bank in ("newyk_l3", "dialog1", "birdiespeech", "bristolspeech", "claudespeech"):
            copy(ASSETS / "audio/samples" / bank)
    if (PROJECT / "scripts/beaver_dam.gd").is_file() or (PROJECT / "scripts/beaver_dam").is_dir():
        for bank in ("dam_l3", "dialog1", "roofuspeech", "jletspeech", "changspeech", "ricospeech",
                     "bungalowspeech", "tweekspeech", "beaverspeech"):
            copy(ASSETS / "audio/samples" / bank)
    if (PROJECT / "scenes/vab/vab.tscn").is_file():
        for bank in ("space_l1", "dialog1", "duckspeech", "sterniespeech", "robotspeech"):
            copy(ASSETS / "audio/samples" / bank)
    if (PROJECT / "scripts/meer").is_dir():
        for bank in ("space_l3", "dialog1", "roofuspeech", "jletspeech", "changspeech", "ricospeech",
                     "bungalowspeech", "tweekspeech", "20thfoxspeech", "meercatspeech", "robotspeech"):
            copy(ASSETS / "audio/samples" / bank)
    if (PROJECT / ASSETS / "dino_l1_story").is_dir():
        copy(ASSETS / "dino_l1_story")
        for bank in ("dino_l1", "dialog1"):
            copy(ASSETS / "audio/samples" / bank)
    if (PROJECT / ASSETS / "dino_l2_story").is_dir():
        copy(ASSETS / "dino_l2_story")
        for bank in ("dino_l2", "dialog1"):
            copy(ASSETS / "audio/samples" / bank)
    if (PROJECT / "scenes/rumpus_room/rumpus_room.tscn").is_file():
        for bank in ("dino_l3", "dialog1", "micespeech", "sterniespeech"):
            copy(ASSETS / "audio/samples" / bank)
    if (PROJECT / "scenes/temple/slot_machine.tscn").is_file():
        for bank in ("angkr_l2", "dialog1", "jletspeech", "roofuspeech", "bristolspeech"):
            copy(ASSETS / "audio/samples" / bank)
    if (PROJECT / "scenes/bad_place/cast.tscn").is_file():
        copy(ASSETS / "bad_place_story")
        copy(ASSETS / "bad_place_imps")
        for bank in ("angkr_l3", "dialog1", "beaverspeech", "birdiespeech"):
            copy(ASSETS / "audio/samples" / bank)
    if (PROJECT / "scenes/compound/compound.tscn").is_file():
        copy(ASSETS / "compound_story")
        copy(ASSETS / "models/debris")
        for bank in ("dam_l1", "dialog1", "birdiespeech"):
            copy(ASSETS / "audio/samples" / bank)
    if (PROJECT / "scenes/hms/hms.tscn").is_file():
        copy(ASSETS / "final_l1_story")
        for bank in ("final_l1", "dialog1", "viggospeech"):
            copy(ASSETS / "audio/samples" / bank)
        copy(ASSETS / "audio/samples/furfighters/sample_0089.wav")
    if (PROJECT / "scenes/v100/v100.tscn").is_file():
        copy(ASSETS / "final_l2_story")
        for bank in ("final_l2", "dialog1", "beaverspeech", "viggospeech"):
            copy(ASSETS / "audio/samples" / bank)
    if (PROJECT / "scenes/secret_island/secret_island.tscn").is_file():
        copy(ASSETS / "final_l3_story")
        for bank in ("final_l3", "dialog1", "viggospeech", "bristolspeech"):
            copy(ASSETS / "audio/samples" / bank)
    if (PROJECT / ASSETS / "jungle_story").is_dir():
        copy(ASSETS / "jungle_story")
        for bank in ("angkr_l1", "dialog1", "beetlespeech", "bearspeech"):
            copy(ASSETS / "audio/samples" / bank)
    if (PROJECT / "scenes/minigames/pressure_course.tscn").is_file():
        for key, banks in {
            "dam_l2": ("roofusbaby", "beaverspeech", "hbeaverspeech"),
            "space_l2": ("duckspeech", "bristolspeech"),
        }.items():
            for bank in (key, "dialog1", *banks):
                copy(ASSETS / "audio/samples" / bank)
    if (PROJECT / "scenes/sarge").is_dir():
        copy(ASSETS / "audio/samples/bearspeech")
        copy(ASSETS / "audio/samples/dialog1")
        copy(ASSETS / "audio/samples/furfighters/sample_0077.wav")
    if (PROJECT / "scenes/undermill/lessons.tscn").is_file():
        for bank in ("homew_l1", "dialog1", "bristolspeech", "bearspeech", "beaverspeech", "roofuspeech",
                     "jletspeech", "changspeech", "ricospeech", "bungalowspeech", "tweekspeech"):
            copy(ASSETS / "audio/samples" / bank)
    if (PROJECT / "scenes/world_quack/briefing.tscn").is_file():
        copy(ASSETS / "world_quack_briefing")
        for bank in ("newyk_l1", "dialog1", "bristolspeech", "birdiespeech", "roofuspeech",
                     "jletspeech", "changspeech", "ricospeech", "bungalowspeech", "tweekspeech"):
            copy(ASSETS / "audio/samples" / bank)
    for key, (models, voices) in BOSSES.items():
        if not (PROJECT / "scenes/bosses" / f"{key}.tscn").is_file():
            continue
        copy(ASSETS / "bosses" / key)
        for bank in (key, *voices):
            copy(ASSETS / "audio/samples" / bank)
        for model in models:
            copy(ASSETS / "models" / model)
        if key == "space_bs":
            copy(ASSETS / "audio/music/amb_spacesuit.ogg")
        if key == "dino_bs":
            copy(ASSETS / "audio/samples/furfighters/sample_0060.wav")
        if key == "angkr_bs":
            copy(ASSETS / "audio/samples/furfighters/sample_0070.wav")
    if (cinematic_scenes / "credits.tscn").is_file():
        copy(ASSETS / "credits")
        copy(ASSETS / "audio/music/credits.ogg")
    if (PROJECT / "assets").is_dir():
        copy(Path("assets"))
    if (PROJECT / ASSETS / "effects/scripted").is_dir():
        copy(ASSETS / "effects/scripted")
    metadata = stage_native_resources(destination, copy)
    include_runtime_metadata(destination, metadata)
    if fresh_levels:
        for key in PILOT_LEVELS:
            (destination / NATIVE_LEVELS / (key + ".tscn")).unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--fresh-levels", action="store_true", help="rebuild only the pilot scenes in a new staging directory")
    parser.add_argument("--all-playable", action="store_true", help="also stage assets for available campaign levels")
    args = parser.parse_args()
    if args.destination.exists() and any(args.destination.iterdir()):
        parser.error("destination must be an empty directory")
    stage(args.destination, args.fresh_levels, args.all_playable)


if __name__ == "__main__":
    main()
