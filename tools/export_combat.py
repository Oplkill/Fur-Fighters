#!/usr/bin/env python3
"""Bind source weapon, rig and projectile parameters to exported Godot resources."""

import argparse
import json
import struct
import sys
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[1]
AMMO_FAMILIES = [-1, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 6, 6]
CATEGORIES = [0, 0, 0, 0, 1, 1, 5, 5, 5, 5, 2, 2, 3, 17, 10]
LIFETIMES = [0, 21, 21, 21, 6, 6, 100, 100, 90, 90, 100, 1, 40, 50, 30]
SPRITE_SLOTS = (112, 133, 88, 86, 105)
PROJECTILE_MODELS = [0x5AC3C8, 0x5AC3D8, 0x5AC3EC, 0x5AC400, 0x5AC414, 0x5AC420]
CONSTANTS = {
    "collision_epsilon": 0x59449C,
    "bounce": 0x59447C,
    "seeker_response": 0x5AC3B8,
    "seeker_height": 0x5AC3A8,
    "seeker_damping": 0x5AC3AC,
    "grenade_gravity": 0x5AC3B0,
    "seeker_turn": 0x5AC3B4,
    "seeker_smoothing": 0x5AC3BC,
    "seeker_base": 0x5AC3C0,
    "seeker_dot": 0x5AC3C4,
    "seeker_ground_probe": 0x594894,
    "neutron_radius": 0x5945E8,
    "neutron_lifetime": 0x594664,
}


def load_catalog(path):
    return json.loads(path.read_text(encoding="utf-8"))


def generate(source, game, generated):
    sys.path[:0] = [str(source / "prototype"), str(source / "reversed-game/tools")]
    from ffpickups import settings as pickup_settings
    from ffprocedural_pose import procedural_metadata
    from ffweapon_runtime import pistol_metadata
    from prepare_arsenal import definitions

    binary = (game / "furfighters.exe").read_bytes()
    settings = (game / "settings.txt").read_text()
    rows, read = definitions(game)
    pistol = pistol_metadata(binary, settings)
    models = {
        row["source_path"].casefold(): "res://generated/models/" + row["file"]
        for row in load_catalog(generated / "models/manifest.json")["models"]
    }
    sample_rows = load_catalog(generated / "audio/manifest.json")["banks"]["furfighters"]["samples"]
    samples = {
        int(row["index"]): "res://generated/audio/" + row["path"]
        for row in sample_rows
    }

    def model(key):
        return models["models/" + key.replace("\\", "/").casefold()]

    def read_path(address):
        return read(address, 64).split(b"\0", 1)[0].decode("ascii").replace(".r2", ".pml")

    weapons = []
    for row in rows:
        slot = row["id"]
        weapons.append({
            "id": slot,
            "callback": row["fire"],
            "model_scene": model(row["model"]),
            "grip": row["grip"],
            "angles": row["angles"],
            "barrel": [row["barrel_" + component] for component in "xyz"],
            "speed": row["speed"],
            "spread": row["spread"],
            "recoil_amplitude": row["recoil"],
            "cooldown_ticks": row["time"],
            "damage": row["damage"],
            "ammo_cost": row["cost"],
            "pellets": row["pellets"],
            "flags": row["flags"],
            "sound_index": row["sound"],
            "sound_file": samples.get(row["sound"], ""),
            "family": AMMO_FAMILIES[slot],
            "category": CATEGORIES[slot],
            "lifetime": LIFETIMES[slot],
        })
    for field in ("grip", "angles", "barrel", "speed", "spread", "recoil_amplitude", "cooldown_ticks", "damage", "ammo_cost"):
        if weapons[1][field] != pistol[field]:
            raise ValueError(f"pistol source mismatch: {field}")
    profiles = []
    for i in range(6):
        rig = procedural_metadata(binary, i)
        rig["character_id"] = i
        rig["bounds"] = list(struct.unpack("<6f", read(0x5A8360 + i * 24, 24)))
        rig["melee"] = {
            "clip": struct.unpack("<I", read(0x5A7EA0 + i * 120, 4))[0],
            "rate": struct.unpack("<f", read(0x5A71D0 + i * 156, 4))[0],
            "bone": struct.unpack("<I", read(0x5A75F4 + i * 4, 4))[0],
            "damage": struct.unpack("<I", read(0x5A880C + i * 4, 4))[0],
            "style": struct.unpack("<I", read(0x5A84F8 + i * 4, 4))[0],
            "sound": struct.unpack("<I", read(0x5A8444 + i * 28, 4))[0],
        }
        rig["melee"]["sound_file"] = samples[rig["melee"]["sound"]]
        profiles.append(rig)
    return {
        "format": "prototype.arsenal.v1",
        "weapons": weapons,
        "characters": profiles,
        "ammo": pickup_settings(settings),
        "source_settings": pistol["settings_values"],
        "initial_rounds": pistol["initial_ammo"],
        "initial_seed": 12345,
        "noise_scale": pistol["noise_scale"],
        "spread_divisor": pistol["spread_divisor"],
        "recoil_scale": pistol["recoil_scale"],
        "simulation_rate": 30,
        "projectile_models": [model(read_path(address)) for address in PROJECTILE_MODELS],
        "flight_sounds": {str(index): samples[index] for index in [0x47, 0x4A, 0x6A, 0x38, 0x78, 0x3D, 0x44, 0x34, 0x65, 0x82]},
        "loop_samples": [samples[row["index"]] for row in sample_rows if row["source_record"][0] & 8],
        "projectile_sprites": {str(slot): f"res://generated/combat/atlas_{slot:03d}.png" for slot in SPRITE_SLOTS},
        "projectile_rotations": [struct.unpack("<f", read(address, 4))[0]
                                 for address in (0x5944B0, 0x594AD0, 0x594ACC, 0x594AC8)],
        "projectile_constants": {key: struct.unpack("<f", read(address, 4))[0] for key, address in CONSTANTS.items()},
    }


def export_sprites(game, folder, slots=SPRITE_SLOTS):
    from ffatlas import linearize_page, read_atlas
    from PIL import Image

    atlas = read_atlas((game / "PAKDATA/Level.pak").read_bytes())
    for slot in slots:
        tile = atlas.sprite(atlas.slots()[slot])
        page = tile["page"]
        indexed_alpha = page >= atlas.counts[0]
        page_index = page - atlas.counts[0] if indexed_alpha else page
        data = atlas.sections[int(indexed_alpha)][page_index * 131072:(page_index + 1) * 131072]
        pixels = bytearray()
        for value, in struct.iter_unpack("<H", linearize_page(data)):
            if indexed_alpha:
                pixels.extend(((value >> 8 & 15) * 17, (value >> 4 & 15) * 17,
                               (value & 15) * 17, (value >> 12 & 15) * 17))
            else:
                pixels.extend(((value >> 10 & 31) * 255 // 31, (value >> 5 & 31) * 255 // 31,
                               (value & 31) * 255 // 31, 255 if value & 32768 else 0))
        x, y = tile["uv"]
        width, height = tile["span"]
        image = Image.frombytes("RGBA", (256, 256), bytes(pixels))
        image.crop((x, y, x + width, y + height)).save(folder / f"atlas_{slot:03d}.png")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", required=True, type=Path)
    parser.add_argument("--game-dir", required=True, type=Path)
    parser.add_argument("--generated", type=Path, default=PROJECT / "generated")
    args = parser.parse_args()
    source, game = args.source_project.resolve(strict=True), args.game_dir.resolve(strict=True)
    folder = args.generated / "combat"
    if folder.resolve().is_relative_to(source):
        parser.error("output must be outside the source project")
    data = generate(source, game, args.generated)
    folder.mkdir(parents=True, exist_ok=True)
    # Character hit fluff, automatic muzzle ray and character hit flash.
    export_sprites(game, folder, (*SPRITE_SLOTS, 5, 10, 54))
    target = folder / "arsenal.json"
    target.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    print(f"{target}: {len(data['weapons'])} weapons, {len(data['characters'])} rig profiles")


if __name__ == "__main__":
    main()
