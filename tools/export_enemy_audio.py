#!/usr/bin/env python3
"""Pair confirmed source combat-cue IDs with the exported PCM samples."""

import argparse
import json
from pathlib import Path
import sys

from export_pickups import write_json


PROJECT = Path(__file__).resolve().parents[1]
BANKS = dict(enumerate(("armadillo", "chameleon", "croc", "fox", "gronda", "pcock", "shrimp",
                       "bambithumper", "hatbear", "happybears", "viggoclone", "uberbear", "voodoobear"), 4))
BANKS[0] = "furfighters"


def export(source):
    sys.path[:0] = [str(source / "prototype")]
    from prepare_arsenal import definitions, enemy_audio_rows

    _, read = definitions(source / "orig_game/Fur Fighters")
    files = {str(actor_type): [sample_path(sample) for sample in ids]
             for actor_type, ids in enemy_audio_rows(read).items()}
    idle_source = source / "reversed-game/reports/enemy-idle-audio-source.json"
    idle = {str(int(actor_type, 16)): [sample_path(sample) for sample in row["samples"]]
            for row in json.loads(idle_source.read_text(encoding="utf-8"))["tables"] for actor_type in row["types"]}
    write_json(PROJECT / "generated/combat/enemy_audio.json",
               {"format": "prototype.enemy_audio.v1", "cues": files, "idle": idle})
    samples = {path for table in (files, idle) for cues in table.values() for path in cues if path}
    print(f"{len(files)} source enemy families, {len(idle)} idle tables, {len(samples)} WAV samples")


def sample_path(sample):
    if sample == 0xffffffff:
        return ""
    bank = BANKS[sample >> 16]
    path = f"generated/audio/samples/{bank}/sample_{sample & 0xffff:04d}.wav"
    if not (PROJECT / path).is_file():
        raise ValueError(f"Missing exported enemy sample {sample:#x} at {path}")
    return "res://" + path


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    export(parser.parse_args().source_project.resolve(strict=True))
