#!/usr/bin/env python3
"""Export the retained 73B0 render strips used for positional crash sounds."""

import argparse
import json
from pathlib import Path
import struct

from bake_vehicle_queries import exact, PROJECT


def export(cache):
    folder = PROJECT / "generated/space_l2"
    source = json.loads((folder / "scene.json").read_text(encoding="utf-8"))
    ids = {row["parent"] for row in source["placements"] if row["actor_type"] == 0x73B0 and row["flags"] in {4, 8}}
    strips = {}
    with cache.open("rb") as stream:
        if exact(stream, 8) != b"FFCSND01" or exact(stream, 64).decode() != source["source"]["sha256"]:
            raise ValueError("Crash geometry is for a different map revision")
        for _ in range(struct.unpack("<I", exact(stream, 4))[0]):
            owner, count = struct.unpack("<II", exact(stream, 8))
            records = []
            for _ in range(count):
                length = struct.unpack("<I", exact(stream, 4))[0]
                if length < 3:
                    raise ValueError("Invalid crash render strip")
                records.append(list(struct.iter_unpack("<3f", exact(stream, length * 12))))
            if owner in ids:
                strips[f"apos_{owner:04d}"] = records
        if stream.read(1) or len(strips) != len(ids) or any(not group for group in strips.values()):
            raise ValueError("Source obstacle/strip count mismatch")
    (folder / "race_crash_strips.json").write_text(json.dumps(strips, separators=(",", ":")), encoding="utf-8")
    print(f"{len(strips)} obstacle render-strip owners")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cache", type=Path)
    export(parser.parse_args().cache)
