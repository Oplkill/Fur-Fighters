#!/usr/bin/env python3
"""Extract the exact source atlas tiles used by the supported ECB1 particles."""

import argparse
from pathlib import Path
import sys

from export_combat import PROJECT, export_sprites


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    args = parser.parse_args()
    source = args.source_project.resolve(strict=True)
    sys.path.insert(0, str(source / "reversed-game/tools"))
    folder = PROJECT / "generated/effects/scripted"
    folder.mkdir(parents=True, exist_ok=True)
    export_sprites(source / "orig_game/Fur Fighters", folder, (1, 2, 3, 40, 65))
