#!/usr/bin/env python3
"""Export the 8803 rain streak and its two source impact sprites from Level.pak."""

import argparse
from pathlib import Path
import sys


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", type=Path, required=True)
    parser.add_argument("--game-dir", type=Path, required=True)
    parser.add_argument("--target-project", type=Path, required=True)
    args = parser.parse_args()
    source = args.source_project.resolve(strict=True)
    target = args.target_project.resolve(strict=True)
    if target.is_relative_to(source):
        parser.error("Output must be outside the source project.")
    sys.path[:0] = [str(source / "reversed-game/tools"), str(target / "tools")]
    from export_combat import export_sprites

    folder = target / "generated/effects/scripted"
    folder.mkdir(parents=True, exist_ok=True)
    export_sprites(args.game_dir, folder, (15, 16, 17, 18, 19, 20, 39, 137))


if __name__ == "__main__":
    main()
