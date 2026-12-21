#!/usr/bin/env python3
"""Export the four retained Rumpus Room secondary strips and their alias textures."""

import argparse
from copy import copy
import hashlib
import json
from pathlib import Path
import struct

from export_port_assets import TextureStore, ground_primitives, load_readers, publish
from gltf import Document, write_json
from models import resolve_asset


LEVEL_KEY = "dino_l3"
SECTION_INDEX = 548
SCREEN_SLOT = 225


class SecondaryPass:
    ground_material = staticmethod(lambda section: 1)

    def __init__(self, materials):
        self.ground_cull_recipes = materials.ground_cull_recipes


def export(source, game, workspace, target):
    ffdeep, fftool, _, materials = load_readers(source)
    from ffbinding import runtime_flags

    scene = json.loads((workspace / LEVEL_KEY / "scene.json").read_text(encoding="utf-8"))
    raw = resolve_asset(game / "Levels", "dino_l3.lpc").read_bytes()
    checksum = hashlib.sha256(raw).hexdigest()
    if checksum != scene["source"]["sha256"]:
        raise ValueError("Rumpus Room secondary pass uses a different source revision.")
    mesh = ffdeep.read_pgms(next(data for tag, _, data in fftool.read_lpc(raw) if tag == b"PGMS"))
    source_section = mesh.static_sections[SECTION_INDEX]
    flags = runtime_flags(struct.unpack_from("<I", source_section.prefix, 212)[0])
    if not flags & 0x100 or flags & 0x2280:
        raise ValueError("Rumpus Room screen does not select the recovered static secondary pass.")
    source_strips = [struct.unpack_from("<H", header, 6)[0] for header, _ in source_section.strips]
    if source_strips != [SCREEN_SLOT] * 4:
        raise ValueError("Unexpected secondary texture references in the authored screen strips.")
    secondary = copy(source_section)
    secondary.strips = [(header[:4] + header[6:8] + header[6:], corners)
                        for header, corners in source_section.strips]
    alias_actors = [a for a in scene["placements"]
                    if a["actor_type"] == 0xE8F1 and a["parameters"][0] == SCREEN_SLOT]
    slots = sorted({a["parameters"][1] for a in alias_actors} | {SCREEN_SLOT})
    database = fftool.read_tdb((game / "texdb.tdb").read_bytes())
    document = Document()
    texture_store = TextureStore(document, target, database, materials.decode_texture)
    primitives, triangles, issues = ground_primitives(
        document, secondary, mesh, texture_store, SecondaryPass(materials), True)
    if issues or not primitives:
        raise ValueError("Screen secondary strips have unresolved geometry.")
    mesh_id = document.append("meshes", {"name": "RumpusScreen", "primitives": primitives})
    document.node(name="RumpusScreen", matrix=struct.unpack_from("<16f", secondary.prefix, 4),
                  mesh=mesh_id, extras={"source_section": SECTION_INDEX, "texture_slot": SCREEN_SLOT})
    texture_paths = {}
    for slot in slots:
        index, _, _ = texture_store.image(*mesh.textures[slot])
        image_index = document.data["textures"][index]["source"]
        texture_paths[slot] = document.data["images"][image_index]["uri"]
    document.write(target / "screen.gltf")
    write_json(target / "screen.json", {"source_sha256": checksum, "static_section": SECTION_INDEX,
               "texture_slots": texture_paths, "source_actor_ids": [a["id"] for a in alias_actors],
               "strips": len(source_strips), "triangles": triangles})
    return {"strips": len(source_strips), "triangles": triangles, "textures": len(slots)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    parser.add_argument("game_directory", type=Path)
    parser.add_argument("output_root", type=Path)
    args = parser.parse_args()
    output = args.output_root.resolve()
    if output.is_relative_to(args.game_directory.resolve()):
        raise ValueError("Export into the Godot workspace.")
    print(publish(output / "dino_l3_secondary", lambda path: export(
        args.source_project.resolve(), args.game_directory.resolve(), output, path)))


if __name__ == "__main__":
    main()
