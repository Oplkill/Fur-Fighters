#!/usr/bin/env python3
"""Extract the authored secondary strips of the Temple's three reels."""

import argparse
from copy import copy
import hashlib
import json
from pathlib import Path
import struct

from export_port_assets import TextureStore, ground_primitives, load_readers, publish
from gltf import Document, write_json
from models import resolve_asset


class SecondaryPass:
    ground_material = staticmethod(lambda section: 1)

    def __init__(self, culling):
        self.culling = culling

    def ground_cull_recipes(self, section):
        return self.culling


def export(source, game, existing, destination):
    ffdeep, fftool, _, materials = load_readers(source)
    from ffbinding import runtime_flags

    scene = json.loads((existing / "angkr_l2/scene.json").read_text(encoding="utf-8"))
    raw = resolve_asset(game / "Levels", "angkr_l2.lpc").read_bytes()
    checksum = hashlib.sha256(raw).hexdigest()
    if checksum != scene["source"]["sha256"]:
        raise ValueError("Temple reel mesh uses a different source revision.")
    level = ffdeep.read_pgms(next(data for tag, _, data in fftool.read_lpc(raw) if tag == b"PGMS"))
    document = Document()
    database = fftool.read_tdb(resolve_asset(game, "texdb.tdb").read_bytes())
    textures = TextureStore(document, destination, database, materials.decode_texture)
    rows = []
    for actor in scene["placements"]:
        if actor["actor_type"] != 0xE945:
            continue
        section_index = actor["parameters"][0]
        section = level.dynamic_sections[section_index]
        flags = runtime_flags(struct.unpack_from("<I", section.prefix, 212)[0])
        if flags != 0x153:
            raise ValueError(f"Unverified draw flags for section {section_index}: {flags:x}.")
        secondary = copy(section)
        source_groups = list(materials.ground_cull_recipes(section))
        included = [index for index, (header, _) in enumerate(section.strips)
                    if struct.unpack_from("<H", header, 6)[0] != 0xffff]
        secondary.strips = []
        for index in included:
            header, corners = section.strips[index]
            secondary.strips.append((header[:4] + header[6:8] + header[6:], corners))
        if len(secondary.strips) != 12:
            raise ValueError(f"Wrong strip count in section {section_index}.")
        primitives, triangle_count, issues = ground_primitives(
            document, secondary, level, textures, SecondaryPass([source_groups[index] for index in included]), True)
        if issues or not primitives:
            raise ValueError(f"Unresolved reel geometry in section {section_index}.")
        identifier = actor["id"]
        mesh = document.append("meshes", {"name": identifier, "primitives": primitives})
        document.node(name=identifier, mesh=mesh)
        rows.append({"placement": identifier, "section": section_index,
                     "strips": len(secondary.strips), "triangles": triangle_count})
    if len(rows) != 3:
        raise ValueError("Temple must have three authored reels.")
    document.write(destination / "reels.gltf")
    write_json(destination / "reels.json", {"source_sha256": checksum, "reels": rows})
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    parser.add_argument("game_directory", type=Path)
    parser.add_argument("output_root", type=Path)
    args = parser.parse_args()
    output = args.output_root.resolve()
    game = args.game_directory.resolve()
    if output.is_relative_to(game):
        raise ValueError("Export into the Godot workspace.")
    print(publish(output / "temple_reels", lambda folder: export(args.source_project.resolve(), game, output, folder)))


if __name__ == "__main__":
    main()
