#!/usr/bin/env python3
"""Export the live shield beetle and both helper rig variants."""

import argparse
import json
from pathlib import Path
import shutil
import struct
import sys
from tempfile import TemporaryDirectory

from export_port_assets import TextureStore, load_readers
from models import resolve_asset, write_player_model


def export_helper_aim(source, game, output):
    sys.path.insert(0, str(source / "reversed-game/tools"))
    from ffplayer_animation import executable_reader

    read = executable_reader((game / "furfighters.exe").read_bytes())
    # +68/+6c in 004FDD8A. Weapon copies inherit the corresponding pair.
    bounds = [(0x4FDE30, 0x4FDE3A), (0x4FE000, 0x4FE00A), (0x4FE1C5, 0x4FE1CF), 2,
              (0x4FE430, 0x4FE43A), 4, (0x4FE739, 0x4FE743), 6, (0x4FE9B1, 0x4FE9BB),
              (0x4FEBBF, 0x4FEBC9), (0x4FECA8, 0x4FECB2), 10, None,
              (0x4FF113, 0x4FF11D), 13]
    windows = []
    for pair in bounds:
        if pair is None:
            windows.append([0.0, 0.0])
        elif isinstance(pair, int):
            windows.append(windows[pair])
        else:
            for address, displacement in zip(pair, (0x68, 0x6C)):
                opcode, modrm, field = read(address, 3)
                if opcode != 0xC7 or modrm & 0xF8 != 0x40 or field != displacement:
                    raise ValueError(f"Unexpected helper aim initializer at {address:08X}")
            windows.append([struct.unpack("<f", read(address + 3, 4))[0] for address in pair])
    (opcode, address, distance) = struct.unpack("<2sIf", read(0x42C165, 10))
    if opcode != b"\xc7\x05" or address != 0x6AD884:
        raise ValueError("Unexpected helper target range initializer")
    (output / "helper_aim.json").write_text(
        json.dumps({"weapon_yaw_windows": windows, "range": distance}, indent=2) + "\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", type=Path, required=True)
    parser.add_argument("--game-dir", type=Path, required=True)
    parser.add_argument("--generated", type=Path, required=True)
    args = parser.parse_args()
    source = args.source_project.resolve(strict=True)
    game = args.game_dir.resolve(strict=True)
    generated = args.generated.resolve(strict=True)
    if generated.is_relative_to(source):
        parser.error("Output must be outside the source project.")

    readers = load_readers(source)
    database = readers[1].read_tdb((game / "texdb.tdb").read_bytes())
    output = generated / "powerups"
    output.mkdir(exist_ok=True)
    export_helper_aim(source, game, output)
    for filename, groups in (("B_Shield.skl", (0,)), ("meercat.skl", (0, 1))):
        path = resolve_asset(game / "Skeletons", filename)
        key = path.stem.casefold()
        with TemporaryDirectory(dir=output) as temporary:
            staging = Path(temporary)
            write_player_model(
                game, path, key, {"character_index": None, "roles": {}}, 30.0, database,
                readers, TextureStore, staging, preserve_mesh_groups=True, selected_groups=groups,
            )
            shutil.copytree(staging, output / key, dirs_exist_ok=True)
        print(f"{path.name}: groups {groups}, GLB and source animation sample metadata")


if __name__ == "__main__":
    main()
