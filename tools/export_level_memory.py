#!/usr/bin/env python3
"""Print editable Godot 4BD5 owner/PID entries from a retained APOS export."""

import argparse
import json
from pathlib import Path

from export_quests import persistent_indices


def memory_property(scene):
    actors = scene["placements"]
    allocated = persistent_indices(actors)
    entries = [f'&"{actor["id"]}": {allocated[actor["index"]]}'
               for actor in actors if actor["actor_type"] == 0x4BD5]
    return "memory_ids = Dictionary[StringName, int]({\n" + ",\n".join(entries) + "\n})"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scene", type=Path, help="generated/<key>/scene.json")
    print(memory_property(json.loads(parser.parse_args().scene.read_text(encoding="utf-8"))))
