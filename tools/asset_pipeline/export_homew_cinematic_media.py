#!/usr/bin/env python3
"""Export HomeW_CS presentation metadata without opening an engine or sound device."""

import argparse
import json
from pathlib import Path
import struct
import sys


def casefold_child(parent, key):
    return next(path for path in parent.iterdir() if path.name.casefold() == key.casefold())


def export(source_project, game, level):
    sys.path[:0] = [str(source_project / "reversed-game/tools"), str(source_project / "prototype")]
    from ffbackground import background
    from ffplayer_animation import executable_reader
    from fftool import read_pak

    atlas = read_pak(casefold_child(casefold_child(game, "PAKDATA"), "Level.pak").read_bytes())
    font_index = struct.unpack_from("<I", atlas[5], 4)[0]
    font = atlas[4][font_index * 780 : (font_index + 1) * 780]
    if len(font) != 780:
        raise ValueError("HomeW_CS font table is incomplete")
    read = executable_reader(casefold_child(game, "furfighters.exe").read_bytes())

    def number(address):
        return struct.unpack("<f", read(address, 4))[0]

    sky = background(game, level)
    paths = []
    for layer in sky["layers"]:
        resource = Path(layer["file"]).relative_to("models").with_suffix("")
        key = "-".join(part.casefold() for part in resource.parts)
        paths.append(f"models/{key}/{key}.glb")
    data = {
        "format": "prototype.homew_cs.media.v1",
        "font_source": "PAKDATA/Level.pak section 4, font index stored at section 5 + 4",
        "control_lengths_source": "0x59dff4",
        "font": font.hex(),
        "control_lengths": read(0x59DFF4, 32).hex(),
        "effect_ranges": [[number(0x5A03D8 + i * 8), number(0x5A011C + i * 8)] for i in range(5)],
        "creation_range": number(0x5A013C),
        "loop_fade_divisor": number(0x594600),
        "sky": {
            "source": "levels.txt HomeW_CS source settings; PML layer order sky2, sky and sky3",
            "rotation": sky["rotation"],
            "fog_rgb": sky["fog_rgb"],
            "fog_density": sky["fog_density"],
            "radius": max((layer["radius"] for layer in sky["layers"]), default=1.0),
            "paths": paths,
        },
    }
    if level != "homew_cs":
        data["format"] = "prototype.cinematic_media.v1"
        data["key"] = level
        data["sky"]["source"] = f"levels.txt {level} source settings; PML layer order sky2, sky and sky3"
        data["sky"]["slots"] = [layer["slot"] for layer in sky["layers"]]
    if level == "homew_bs":
        data["speaker_hold_ticks"] = struct.unpack("<i", read(0x59E014, 4))[0]
        music = {}
        for index in (37, 47):
            slot = struct.unpack("<I", read(0x5A0144 + index * 4, 4))[0]
            pointer = struct.unpack("<I", read(0x5B4958 + slot * 4, 4))[0]
            filename = read(pointer, 96).split(b"\0", 1)[0].decode("ascii")
            music[str(index)] = "audio/music/" + Path(filename).with_suffix(".ogg").name.lower()
        data["music"] = music
    return data


def export_finale_geometry(game, output):
    from ffdeep import read_pgms
    from ffplayer_animation import executable_reader
    from fftool import read_lpc, read_tdb
    from native_materials import decode_texture

    source_level = game / "Levels/homew_bs.lpc"
    blocks = {tag: data for tag, _, data in read_lpc(source_level.read_bytes())}
    mesh = read_pgms(blocks[b"PGMS"])
    read = executable_reader((game / "furfighters.exe").read_bytes())
    tdb = read_tdb((game / "texdb.tdb").read_bytes())

    def name(header):
        return header[4:36].split(b"\0", 1)[0].lower()

    bank = {name(header): data for header, data in tdb.textures}

    def image(texture, file):
        header, data = mesh.textures[texture]
        decode_texture(header, bank.get(name(header), data)).save(output / file)
        return f"res://generated/homew_bs/{file}"

    placements = list(struct.iter_unpack("<4H16f4iII", blocks[b"APOS"]))
    tower_id, tower = next((i, row) for i, row in enumerate(placements) if row[0] == 0xFF5A)
    outside = list(struct.iter_unpack("<4f", read(0x59FCA0, 2 * 13 * 16)))
    inside = list(struct.iter_unpack("<4f", read(0x59FE40, 2 * 7 * 16)))
    water = []
    for i, row in enumerate(placements):
        if row[0] != 0x8B1F:
            continue
        if row[1] != 65535:
            raise ValueError(f"Unsupported moving finale water parent at APOS {i}")
        pose = list(row[4:20])
        width, depth, tag, texture = row[20:24]
        flags = row[25]
        extent = (-width / 128, depth / 128)
        for axis, span in zip((0, 8), extent):
            if span < 0:
                for k in range(3):
                    pose[12 + k] += pose[axis + k] * span
        water.append({
            "source_id": f"apos_{i:04d}",
            "matrix": pose,
            "size": [abs(value) for value in extent],
            "flags": flags,
            "tag": tag if flags & 0x400 else 0x2D0A00,
            "texture": None if flags & 0x200 else image(texture, f"water_{i:04d}.png"),
        })
    return {
        "tower": {
            "source_id": f"apos_{tower_id:04d}",
            "texture": image(tower[20], "tower_0136.png"),
            "outside": [outside[:13], outside[13:]],
            "inside": [inside[:7], inside[7:]],
            "scale": tower[21] / 128 * 0.33333,
        },
        "water": water,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", type=Path, required=True)
    parser.add_argument("--game-dir", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--level", default="homew_cs")
    parser.add_argument("--finale-sidecars", type=Path)
    args = parser.parse_args()
    game = args.game_dir.resolve(strict=True)
    if args.output.resolve().is_relative_to(game):
        parser.error("the output must be outside the resource source")
    source = args.source_project.resolve(strict=True)
    data = export(source, game, args.level)
    if args.level == "homew_bs":
        if args.finale_sidecars is None or args.finale_sidecars.resolve().is_relative_to(game):
            parser.error("--finale-sidecars outside the asset source is required for HomeW_BS")
        data.update(export_finale_geometry(game, args.finale_sidecars))
    args.output.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
