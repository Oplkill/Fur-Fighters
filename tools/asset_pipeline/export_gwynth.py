#!/usr/bin/env python3
"""Convert the original Gwynth cast, authored audio bindings and breath sprite."""

import argparse
import hashlib
import json
from pathlib import Path
import struct
import sys

from export_homew_cinematic_media import casefold_child
from export_port_assets import TextureStore, load_readers
from models import shared_skeleton_textures, write_skeletons
from navigation import replace_json
from media import static_tables


def write_cast(source, game, output, scene, boss_references, extra_models=(), placement_models=None):
    actors = {}
    for row in scene["placements"]:
        actor = row["actor_type"]
        if placement_models is not None and row["id"] in placement_models:
            model = placement_models[row["id"]]
        elif actor in boss_references:
            model = boss_references[actor]
        elif actor == 0xB30:
            model = "npc/general.skl"
        elif actor == 0x9A02:
            text = scene["text"][row["parameters"][0] - 1]
            model = Path(text.replace("\\", "/")).with_suffix(".skl").as_posix().casefold()
        else:
            continue
        actors[row["id"]] = model
    readers = load_readers(source)
    texture_db = readers[1].read_tdb(casefold_child(game, "texdb.tdb").read_bytes())
    skeletons = output / "skeletons"
    skeletons.mkdir(parents=True, exist_ok=True)
    references = sorted(set(actors.values()) | set(extra_models))
    # The authored story texture bank admits the first image in model name order.
    overrides = shared_skeleton_textures(game, references, readers[0])
    stats = write_skeletons(game, source, references, {}, texture_db, readers, TextureStore, skeletons,
                            texture_overrides=overrides)
    if stats["unresolved"]:
        raise ValueError(f"A {scene['level_key']} cast skeleton failed to convert; see {skeletons / 'manifest.json'}")
    return actors, stats["skeletons"]


def export(source, game, generated, output):
    sys.path.insert(0, str(source / "reversed-game/tools"))
    from PIL import Image
    from ffatlas import PAGE_BYTES, linearize_page, read_atlas

    key = "newyk_bs"
    scene = json.loads((generated / key / "scene.json").read_text(encoding="utf-8"))
    lpc = casefold_child(casefold_child(game, "Levels"), key + ".lpc")
    digest = hashlib.sha256(lpc.read_bytes()).hexdigest()
    placements = scene["placements"]
    if (digest != scene["source"]["sha256"] or placements[6]["actor_type"] != 0xE6CA
            or placements[6]["parent"] != 77 or len(scene["paths"]) != 12):
        raise ValueError("Gwynth requires the matching E6CA arena and WPTS export")
    actors, count = write_cast(source, game, output, scene, {0xE6CA: "bosses/momtweek.skl"})

    read = static_tables(game)
    story = json.loads((source / "lab/saving-gwynth/scene/story-npcs.json").read_text(encoding="utf-8"))
    if story["sha256"] != digest:
        raise ValueError("Gwynth constructor poses do not match the arena source")
    constructed = {f"apos_{row['index']:04d}": row["constructor_matrix"]
                   for row in story["records"] if row.get("constructor_matrix") is not None}
    path = casefold_child(casefold_child(game, "PAKDATA"), "Level.pak")
    atlas = read_atlas(path.read_bytes())
    font_index = struct.unpack_from("<I", atlas.sections[5], 4)[0]
    font = atlas.sections[4][font_index * 780:(font_index + 1) * 780]
    flame = atlas.sprite(atlas.slots()[0x75])
    alpha_page = flame["page"] >= atlas.counts[0]
    layer = flame["page"] - atlas.counts[0] if alpha_page else flame["page"]
    raw = linearize_page(atlas.sections[int(alpha_page)][layer * PAGE_BYTES:(layer + 1) * PAGE_BYTES])
    pixels = bytearray()
    for pixel, in struct.iter_unpack("<H", raw):
        if alpha_page:
            pixels.extend(((pixel >> 8 & 15) * 17, (pixel >> 4 & 15) * 17,
                           (pixel & 15) * 17, (pixel >> 12) * 17))
        else:
            pixels.extend(((pixel >> 10 & 31) * 255 // 31, (pixel >> 5 & 31) * 255 // 31,
                           (pixel & 31) * 255 // 31, 255 if pixel & 0x8000 else 0))
    x, y = flame["uv"]
    width, height = flame["span"]
    Image.frombytes("RGBA", (256, 256), bytes(pixels)).crop((x, y, x + width, y + height)).save(output / "breath.png")

    names = ("breath", "ground", "wings", "hit", "defeat", "climb", "impact", "launch")
    addresses = (0x5A0340, 0x5A0344, 0x5A0348, 0x5A034C, 0x5A0350, 0x5A0354, 0x5A0358, 0x5A036C)
    sounds = {}
    for name, address in zip(names, addresses):
        handle = struct.unpack("<I", read(address, 4))[0]
        if handle >> 16 != 3:
            raise ValueError("Unexpected E6CA effect bank")
        native = handle & 0xFFFF
        sounds[name] = f"res://generated/audio/samples/newyk_bs/sample_{native:04d}.wav"
    replace_json(output / "manifest.json", {
        "format": "prototype.gwynth.v1", "source_sha256": digest, "models": actors,
        "flame_texture": "breath.png", "fireball_model": "res://generated/models/mt_fball/mt_fball.glb",
        "sounds": sounds, "sound_ranges": struct.unpack("<4f", read(0x5A0130, 16)),
        "fireball_gravity": struct.unpack("<f", read(0x5A5CD8, 4))[0],
        "player_bounds": [struct.unpack("<6f", read(0x5A8360 + i * 24, 24)) for i in range(6)],
        "font": font.hex(), "control_lengths": read(0x59DFF4, 32).hex(),
        "cast_pose": constructed, "general_rates": struct.unpack("<4f", read(0x59B240, 16)),
    })
    print(f"{len(actors)} authored cast placements, {count} SKL and {len(sounds)} boss sounds")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", type=Path, required=True)
    parser.add_argument("--game-dir", type=Path, required=True)
    parser.add_argument("--generated", type=Path, default=Path("generated"))
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    source = args.source_project.resolve(strict=True)
    game = args.game_dir.resolve(strict=True)
    output = (args.output or args.generated / "bosses/newyk_bs").resolve()
    if output.is_relative_to(source) or output.is_relative_to(game):
        parser.error("Gwynth output must be outside the source project and assets")
    export(source, game, args.generated, output)


if __name__ == "__main__":
    main()
