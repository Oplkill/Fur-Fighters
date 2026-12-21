"""Export native WAV, SRF, LNG and FPP inputs without launching playback."""

import hashlib
import json
import re
import shutil
import struct
import subprocess
import wave
from collections import defaultdict

from gltf import write_json
from models import resolve_asset

LANGUAGES = {
    "eng": "en",
    "usa": "en_US",
    "fra": "fr",
    "ger": "de",
    "spa": "es",
}
LANGUAGE_FILES = {
    "English.lng": "en",
    "American.lng": "en_US",
    "French.lng": "fr",
    "German.lng": "de",
    "Spanish.lng": "es",
}
SOUND_BANKS = {
    0: "furfighters", 3: "space_bs", 4: "armadillo", 5: "chameleon",
    6: "croc", 7: "fox", 8: "gronda", 9: "pcock", 10: "shrimp",
    11: "bambithumper", 12: "hatbear", 13: "happybears",
    14: "viggoclone", 15: "uberbear", 16: "voodoobear",
}
SAFE_ID = re.compile(r"[a-z0-9][a-z0-9_-]*")


def asset_id(value):
    value = value.casefold()
    if not SAFE_ID.fullmatch(value):
        raise ValueError(f"Unsafe asset name {value}")
    return value


def static_tables(game):
    from ffplayer_animation import executable_reader

    # The existing reader checks the known fingerprint and returns bytes from PE sections.
    return executable_reader((game / "furfighters.exe").read_bytes())


def table_string(read, address):
    out = bytearray()
    for i in range(128):
        letter = read(address + i, 1)
        if letter == b"\0":
            return out.decode("cp1252")
        out.extend(letter)
    raise ValueError("Unterminated metadata-table string")


def export_music_routes(game, music):
    from fflevel_navigation import settings

    config = settings(game / "levels.txt")
    read = static_tables(game)
    routes = {}
    named = {entry["id"]: entry["path"] for entry in music}
    for index in range(72):
        address, native_index, world = struct.unpack("<3I", read(0x5A3908 + index * 12, 12))
        if native_index != index:
            raise ValueError("Incorrect level metadata index")
        key = table_string(read, address).casefold()
        if key not in config or "cdtrack" not in config[key]:
            continue
        category = config[key]["type"].upper()
        if category not in ("SELECT", "LEVEL", "BOSS", "DMATCH", "CUTSCENE"):
            continue
        fixed = int(config[key]["cdtrack"])
        if fixed >= 0:
            slots = (read(0x5A0204 + fixed, 1)[0],) * 6
        elif category == "CUTSCENE":
            slots = (-1,) * 6
        else:
            slots = struct.unpack("<6h", read(0x5A6F3C + world * 12, 12))
        mapped = []
        for slot in slots:
            if slot < 0:
                mapped.append(None)
                continue
            pointer, = struct.unpack("<I", read(0x5B4958 + slot * 4, 4))
            filename = table_string(read, pointer)
            identifier = asset_id(filename.rsplit(".", 1)[0])
            mapped.append({
                "slot": slot,
                "source_file": filename,
                "exported": named.get(identifier),
            })
        routes[key] = {"level_id": index, "fixed_track": fixed, "character_slots": mapped}
    return routes


def write_audio(game, readers, output, *, music_enabled=True, banks_selected=None):
    _, fftool, _, _ = readers
    samples = output / "samples"
    songs = output / "music"
    samples.mkdir()
    songs.mkdir()
    banks = {}
    music = []
    unresolved = []
    if banks_selected is None:
        selected = sorted((game / "Samples").iterdir(), key=lambda file: file.name.casefold())
        selected = [path for path in selected if path.suffix.casefold() == ".srf"]
    else:
        selected = [resolve_asset(game / "Samples", name) for name in sorted(set(banks_selected))]

    for path in selected:
        bank_id = asset_id(path.stem)
        source = path.read_bytes()
        bank_output = samples / bank_id
        bank_output.mkdir()
        exported = []
        for index, (header, body) in enumerate(fftool.read_srf(source)):
            record = struct.unpack("<7I", header)
            coding, channels, body_rate, _, alignment, bits = struct.unpack_from("<HHIIHH", body)
            rate = record[4] or body_rate
            length = record[2]
            if (coding != 1 or bits != 16 or channels not in (1, 2) or alignment != channels * 2
                or length <= 32 or length > len(body) or (length - 32) % alignment
                or not 0 < rate <= 192000):
                unresolved.append({
                    "file": path.relative_to(game).as_posix(), "index": index,
                    "reason": "SRF sample is outside the established PCM layout",
                    "record": record, "coding": coding, "channels": channels, "bits": bits,
                })
                continue
            sound = bank_output / f"sample_{index:04d}.wav"
            pcm = body[32:length]  # The source prototype consumes this same bounded byte range.
            with wave.open(str(sound), "wb") as handle:
                handle.setparams((channels, 2, rate, 0, "NONE", "not compressed"))
                handle.writeframes(pcm)
            exported.append({
                "index": index, "slot_one_based": index + 1, "path": sound.relative_to(output).as_posix(),
                "rate": rate, "channels": channels, "frames": len(pcm) // alignment, "source_record": record,
            })
        banks[bank_id] = {
            "source_file": path.relative_to(game).as_posix(), "sha256": hashlib.sha256(source).hexdigest(),
            "samples": exported,
        }
    if music_enabled:
        ffmpeg = shutil.which("ffmpeg")
        if not ffmpeg:
            raise ValueError("ffmpeg is needed to encode Ogg Vorbis")
        for path in sorted((game / "Music").iterdir(), key=lambda file: file.name.casefold()):
            if path.suffix.casefold() != ".wav":
                continue
            identifier = asset_id(path.stem)
            destination = songs / f"{identifier}.ogg"
            result = subprocess.run(
                [ffmpeg, "-nostdin", "-loglevel", "error", "-threads", "1", "-y",
                 "-i", str(path), "-map", "0:a:0", "-c:a", "libvorbis", "-q:a", "5", str(destination)],
                capture_output=True, text=True,
            )
            if result.returncode != 0:
                destination.unlink(missing_ok=True)
                unresolved.append({"file": path.relative_to(game).as_posix(), "reason": result.stderr.strip()})
                continue
            music.append({
                "id": identifier, "source_file": path.relative_to(game).as_posix(),
                "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
                "path": destination.relative_to(output).as_posix(),
            })
    write_json(output / "manifest.json", {
        "format": "prototype.audio.v1",
        "banks": banks,
        "music": music,
        "level_music": export_music_routes(game, music) if music_enabled else {},
        "effects_bank_ids": {index: name for index, name in SOUND_BANKS.items() if name in banks},
        "unresolved": unresolved,
    })
    return {"banks": len(banks), "samples": sum(len(bank["samples"]) for bank in banks.values()),
            "music": len(music), "unresolved": len(unresolved)}


def language_entries(data, fftool):
    try:
        return [item[:-1] for item in fftool.read_lng(data)]
    except ValueError as strict_error:
        # Some translations have alignment bytes after the first NUL. The C++ reader
        # bounds each entry at the next offset and uses the first terminator.
        if data[:4] != b"LNG\x1a":
            raise strict_error
        count, = struct.unpack_from("<I", data, 4)
        base = 8 + 4 * count
        if base > len(data):
            raise strict_error
        offsets = list(struct.unpack_from(f"<{count}I", data, 8)) + [len(data) - base]
        if count and offsets[0] != 0:
            raise strict_error
        result = []
        for start, end in zip(offsets, offsets[1:]):
            if not 0 <= start < end <= len(data) - base:
                raise strict_error
            block = data[base + start:base + end]
            if 0 not in block:
                raise strict_error
            result.append(block.split(b"\0", 1)[0])
        return result


def subtitle_tokens(raw, control_lengths):
    text = bytearray()
    controls = []
    offset = 0
    while offset < len(raw):
        opcode = raw[offset]
        if opcode >= 32:
            text.append(opcode)
            offset += 1
            continue
        length = control_lengths[opcode]
        if not length or offset + length > len(raw):
            raise ValueError(f"Unresolved FPP control {opcode} at byte {offset}")
        controls.append({
            "opcode": opcode, "offset": offset, "character_offset": len(text),
            "arguments": tuple(raw[offset + 1:offset + length]),
        })
        offset += length
    return text.decode("cp1252", errors="replace"), controls


def dialogue_variants(raw, control_lengths):
    if len(raw) < 6:
        raise ValueError("FPP variant is truncated")
    count, = struct.unpack_from("<H", raw)
    offset = 2
    variants = []
    while offset < len(raw):
        category, reset = struct.unpack_from("<2H", raw, offset)
        offset += 4
        lines = []
        for _ in range(count):
            end = raw.find(b"\0", offset)
            if end < 0:
                raise ValueError("FPP line lacks a terminator")
            line = raw[offset:end]
            text, controls = subtitle_tokens(line, control_lengths)
            lines.append({"text": text, "controls": controls, "source_bytes": line.hex()})
            offset = end + 1
        variants.append({"category": category, "reset": reset, "lines": lines})
    return variants


def write_catalogs(game, readers, output):
    _, fftool, _, _ = readers
    read = static_tables(game)
    command_lengths = read(0x59DFF4, 32)
    catalogs = defaultdict(dict)
    language_sources = {}
    dialogue_tables = {}
    speakers = set()
    unresolved = []
    for name, locale in LANGUAGE_FILES.items():
        file = resolve_asset(game, name)
        raw = file.read_bytes()
        records = language_entries(raw, fftool)
        language_sources[locale] = {"file": file.name, "sha256": hashlib.sha256(raw).hexdigest(),
                                    "entries": len(records)}
        for i, entry in enumerate(records):
            catalogs[locale][f"LNG_{i:05d}"] = entry.decode("cp1252", errors="replace")

    for file in sorted((game / "Levels").iterdir(), key=lambda path: path.name.casefold()):
        if file.suffix.casefold() != ".fpp":
            continue
        stem = file.stem.casefold()
        level, _, suffix = stem.rpartition("_")
        if suffix not in LANGUAGES or not SAFE_ID.fullmatch(level):
            unresolved.append({"file": file.relative_to(game).as_posix(), "reason": "Unmapped FPP locale"})
            continue
        locale = LANGUAGES[suffix]
        raw = file.read_bytes()
        table = fftool.read_fpp(raw)
        dialogues = []
        for identifier, metadata, payload in table.records:
            try:
                variants = dialogue_variants(payload, command_lengths)
            except (ValueError, struct.error) as error:
                unresolved.append({"file": file.relative_to(game).as_posix(), "record_id": identifier,
                                   "reason": str(error)})
                dialogues.append({"id": identifier, "metadata": metadata.hex(), "unparsed_bytes": payload.hex()})
                continue
            for variant_index, variant in enumerate(variants):
                for line_index, line in enumerate(variant["lines"]):
                    for command in line["controls"]:
                        if command["opcode"] == 10 and command["arguments"] and command["arguments"][0] > 0:
                            speakers.add(command["arguments"][0] - 1)
                    key = f"FPP_{level.upper()}_{identifier:04X}_{variant_index:02d}_{line_index:02d}"
                    line["translation_key"] = key
                    catalogs[locale][key] = line["text"]
            dialogues.append({"id": identifier, "metadata": metadata.hex(), "variants": variants})
        path = output / "dialogues" / f"{level}.{locale}.json"
        path.parent.mkdir(exist_ok=True)
        write_json(path, {
            "format": "prototype.dialogue.v1",
            "level_key": level,
            "locale": locale,
            "source_file": file.relative_to(game).as_posix(),
            "sha256": hashlib.sha256(raw).hexdigest(),
            "groups": dialogues,
        })
        dialogue_tables.setdefault(level, {})[locale] = path.relative_to(output).as_posix()

    for locale, entries in catalogs.items():
        pathname = output / f"locale.{locale}.po"
        header = ["msgid \"\"", "msgstr \"\"", json.dumps(f"Language: {locale}\n"),
                  json.dumps("Content-Type: text/plain; charset=UTF-8\n"), ""]
        for key, text in sorted(entries.items()):
            header += [f"msgid {json.dumps(key)}", f"msgstr {json.dumps(text, ensure_ascii=False)}", ""]
        pathname.write_text("\n".join(header), encoding="utf-8")
    names = {}
    for index in sorted(speakers):
        address, = struct.unpack("<I", read(0x59E2C4 + index * 4, 4))
        names[index] = table_string(read, address).casefold()
    write_json(output / "manifest.json", {
        "format": "prototype.localization.v1",
        "fallback_locale": "en",
        "locales": {locale: f"locale.{locale}.po" for locale in sorted(catalogs)},
        "lng_sources": language_sources,
        "dialogues": dialogue_tables,
        "speaker_banks": names,
        "unresolved": unresolved,
    })
    return {"locales": len(catalogs), "dialogue_tables": sum(map(len, dialogue_tables.values())),
            "unresolved": len(unresolved)}
