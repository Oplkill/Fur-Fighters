#!/usr/bin/env python3
"""Extract source Level.pak slot 52 as the 592F wing texture."""

import argparse
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from export_combat import export_sprites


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
    sys.path.insert(0, str(source / "reversed-game/tools"))
    folder = target / "generated/effects/scripted"
    folder.mkdir(parents=True, exist_ok=True)
    export_sprites(args.game_dir.resolve(strict=True), folder, (52,))


if __name__ == "__main__":
    main()
