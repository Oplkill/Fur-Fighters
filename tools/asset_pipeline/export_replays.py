#!/usr/bin/env python3
"""Decode the three retained demonstration tapes into typed Godot resources."""

import argparse
import hashlib
import json
from pathlib import Path
import struct

from export_port_assets import load_readers, publish
from media import table_string
from models import resolve_asset


PROJECT = Path(__file__).resolve().parents[2]


def word(data, offset, format="h"):
    return struct.unpack_from("<" + format, data, offset)[0]


def decode(raw, masks):
    count = word(raw, 0x2ca0, "H")
    end = 0x2ca4 + count * 12
    stream_length = word(raw, end, "I")
    stream = bytearray(raw[end + 4:])
    if not count or stream_length != len(stream) or len(stream) < len(masks) or word(raw, 6) != 1:
        raise ValueError("Invalid demonstration structure.")
    cursors = list(range(len(masks)))
    next_run = len(masks)
    xs, ys, buttons = [], [], []
    for offset in range(0x2ca4, end, 12):
        x, y, analogue_left, analogue_right = struct.unpack_from("<hhBB", raw, offset)
        if analogue_left or analogue_right:
            raise ValueError("This demo has additional analogue control data.")
        pressed = 0
        for lane, mask in enumerate(masks):
            while not stream[cursors[lane]] & 0x7f:
                if next_run == len(stream):
                    raise ValueError("Truncated demonstration button runs.")
                cursors[lane] = next_run
                next_run += 1
            at = cursors[lane]
            if stream[at] & 0x80:
                pressed |= mask
            stream[at] -= 1
        xs.append(x)
        ys.append(y)
        buttons.append(pressed)
    if [i for i, value in enumerate(buttons) if value & 8] != [count - 1]:
        raise ValueError("Demonstration must have one recorded exit on its last frame.")
    return xs, ys, buttons


def export(source, game, destination):
    load_readers(source)
    from ffplayer_animation import executable_reader

    read = executable_reader((game / "furfighters.exe").read_bytes())
    masks = struct.unpack("<9H", read(0x005b1068, 18))
    nav = json.loads((PROJECT / "generated/navigation.json").read_text(encoding="utf-8"))["levels"]
    maps = {int(row["level_id"]): name for name, row in nav.items() if row.get("level_id") is not None}
    order = []
    for index in range(3):
        pointer, = struct.unpack("<I", read(0x005a0d8c + 4 * index, 4))
        path = table_string(read, pointer).replace("\\", "/")
        raw = resolve_asset(game, path).read_bytes()
        level_index = word(raw, 0x80c)
        level = maps[level_index]
        record = 0x814 + level_index * 0x80
        if word(raw, record, "H") != 0 or not (PROJECT / "scenes/levels" / f"{level}.tscn").is_file():
            raise ValueError(f"Unverified starting conditions for {level}.")
        xs, ys, buttons = decode(raw, masks)
        base = 8
        values = {
            "level": f'&"{level}"', "source_sha256": f'"{hashlib.sha256(raw).hexdigest()}"',
            "character": word(raw, base), "health": word(raw, base + 8, "i"),
            "selected_weapon": word(raw, base + 0x24), "owned_weapons": word(raw, base + 0x20, "I"),
            "ammo": struct.unpack_from("<7h", raw, base + 0x2c),
            "character_health": struct.unpack_from("<6h", raw, base + 0xe),
            "lifetime_tokens": word(raw, base + 0x76), "lifetime_rescues": word(raw, base + 0x78),
            "mouse_x": xs, "mouse_y": ys, "buttons": buttons,
        }
        lines = ['[gd_resource type="Resource" script_class="PortReplayRecord" format=3]', '',
                 '[ext_resource type="Script" path="res://scripts/replay_record.gd" id="record"]', '',
                 '[resource]', 'script = ExtResource("record")']
        for name, value in values.items():
            if isinstance(value, (list, tuple)):
                value = "PackedInt32Array(" + ", ".join(map(str, value)) + ")"
            lines.append(f"{name} = {value}")
        (destination / f"demo_{index}.tres").write_text("\n".join(lines) + "\n", encoding="utf-8")
        order.append((level, len(buttons)))
    return order


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    parser.add_argument("game_directory", type=Path)
    args = parser.parse_args()
    print(publish(PROJECT / "generated/replays", lambda output: export(
        args.source_project.resolve(), args.game_directory.resolve(), output)))
