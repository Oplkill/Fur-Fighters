#!/usr/bin/env python3
"""Export original F401, 4375 and 964C scene TEXS entries as PNG resources."""

import argparse
import hashlib
from io import BytesIO
import json
from pathlib import Path
import sys


def texture_name(header):
    return header[4:36].split(b"\0", 1)[0].decode("cp1252").casefold()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", type=Path, required=True)
    parser.add_argument("--game-dir", type=Path, required=True)
    parser.add_argument("--target-project", type=Path, required=True)
    args = parser.parse_args()
    source = args.source_project.resolve(strict=True)
    game = args.game_dir.resolve(strict=True)
    target = args.target_project.resolve(strict=True)
    if target.is_relative_to(source):
        parser.error("Output must be outside the source project.")

    sys.path[:0] = [str(source / "reversed-game/tools"), str(source / "prototype")]
    from ffdeep import read_pgms
    from fftool import read_lpc, read_tdb
    from native_materials import decode_texture

    generated = target / "generated"
    files = {path.stem.casefold(): path for path in (game / "Levels").iterdir() if path.suffix.casefold() == ".lpc"}
    database = {texture_name(header): data for header, data in read_tdb((game / "texdb.tdb").read_bytes()).textures}
    root = generated / "effects/scripted"
    fields = {"directional": {0xF401: 0}, "attached": {0x4375: 3, 0x964C: 2}}
    for path in sorted(generated.glob("*/scene.json")):
        scene = json.loads(path.read_text(encoding="utf-8"))
        groups = {
            folder: [actor for actor in scene["placements"] if actor["actor_type"] in index_fields]
            for folder, index_fields in fields.items()
        }
        if not any(groups.values()):
            continue
        key = path.parent.name
        raw = files[key].read_bytes()
        if hashlib.sha256(raw).hexdigest() != scene["source"]["sha256"]:
            raise ValueError(f"Source revision mismatch at {key}")
        geometry = read_pgms(next(chunk for tag, _, chunk in read_lpc(raw) if tag == b"PGMS"))
        for group, sources in groups.items():
            if not sources:
                continue
            output = root / group / key
            output.mkdir(parents=True, exist_ok=True)
            slots = sorted({actor["parameters"][fields[group][actor["actor_type"]]] for actor in sources})
            for slot in slots:
                if slot not in range(len(geometry.textures)):
                    raise ValueError(f"Invalid {group} source texture {slot} on {key}")
                header, data = geometry.textures[slot]
                image = decode_texture(header, database.get(texture_name(header), data))
                path = output / f"texs_{slot:04d}.png"
                encoded = BytesIO()
                image.save(encoded, format="PNG")
                payload = encoded.getvalue()
                if not path.is_file() or path.read_bytes() != payload:
                    temporary = path.with_suffix(".tmp")
                    temporary.write_bytes(payload)
                    temporary.replace(path)
            print(f"{key} {group}: {len(sources)} authored sources, {len(slots)} original textures")


if __name__ == "__main__":
    main()
