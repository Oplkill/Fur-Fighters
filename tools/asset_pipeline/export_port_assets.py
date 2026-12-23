#!/usr/bin/env python3
"""Export authored assets from the project's source-compatible prototype containers."""

import argparse
import hashlib
import io
import math
import re
import shutil
import struct
import sys
from collections import defaultdict
from pathlib import Path
from tempfile import TemporaryDirectory

from gltf import Document, repair_uv, write_json
from navigation import index_output, replace_json
from textures import decode_embedded_texture

PROJECT = Path(__file__).resolve().parents[2]
NAME = re.compile(r"[a-z][a-z0-9_]{0,39}")
MATRIX_DESCRIPTION = {
    "storage": "column_major_f32",
    "orientation_columns": [[0, 1, 2], [4, 5, 6], [8, 9, 10]],
    "translation": [12, 13, 14],
    "coordinate_space": "unscaled_native_xyz",
    "up_axis": "+Y",
    "authored_forward_column": "+Z",
}
# The Undermill's secondary surface pass supplies these authored markings.
UNDERMILL_SECONDARY = {
    17: ("catscratch", True), 25: ("catscratch", True),
    26: ("catscratch", True), 32: ("mill_flour", False),
    50: ("catscratch", True),
}
# The two climbable posts in this section use the native secondary texture.
COMPOUND_SECONDARY = {30: ("catscratch_vert", True)}


def load_readers(source_project):
    # These format-only Python modules read supplied data. They never execute a game binary.
    sys.dont_write_bytecode = True
    sys.path[:0] = [str(source_project / "reversed-game/tools"), str(source_project / "prototype")]
    import ffdeep
    import fftool
    import ffworld
    import native_materials
    return ffdeep, fftool, ffworld, native_materials


def rgba(argb):
    return tuple((argb >> shift) & 255 for shift in (16, 8, 0, 24))


def source_texture_name(header):
    return header[4:36].split(b"\0")[0].decode("cp1252").lower()


class TextureStore:
    def __init__(self, document, folder, texture_database, decoder, *, embed=False):
        self.document = document
        self.embed = embed
        self.folder = folder
        (folder / "textures").mkdir()
        self.lookup = {source_texture_name(header): data for header, data in texture_database.textures}
        self.decoder = decoder
        self.images = {}
        self.materials = {}
        document.data["extensionsUsed"] = ["KHR_materials_unlit"]
        self.sampler = document.append(
            "samplers", {"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497}
        )

    def image(self, header, inline):
        name = source_texture_name(header)
        payload = self.lookup.get(name, inline)
        key = hashlib.sha256(header[36:44] + payload).hexdigest()
        if key in self.images:
            return self.images[key]
        image = decode_embedded_texture(header, payload, self.decoder)
        filename = f"textures/{key[:24]}.png"
        image.save(self.folder / filename)
        if self.embed:
            encoded = io.BytesIO()
            image.save(encoded, format="PNG")
            image_data = {
                "bufferView": self.document.view(encoded.getvalue()),
                "mimeType": "image/png",
                "name": name,
            }
        else:
            image_data = {"uri": filename, "name": name}
        image_index = self.document.append("images", image_data)
        texture = self.document.append("textures", {"source": image_index, "sampler": self.sampler})
        self.images[key] = (texture, bool(image.info.get("native_alpha")), name)
        return self.images[key]

    def material(self, texture_record, preset, cull=False, *, forced_mask=False, opacity=1.0, secondary=False):
        texture, native_alpha, name = self.image(*texture_record)
        key = (texture, preset, cull, forced_mask, opacity, secondary)
        if key in self.materials:
            return self.materials[key]
        mode = "BLEND" if opacity < 1.0 or preset in (1, 2) else "MASK" if native_alpha or forced_mask else "OPAQUE"
        color = {"baseColorTexture": {"index": texture}, "metallicFactor": 0}
        if opacity < 1.0:
            color["baseColorFactor"] = [1.0, 1.0, 1.0, opacity]
        data = {
            "name": f"{name}:{mode}:{preset}",
            "pbrMetallicRoughness": color,
            "doubleSided": not cull,
            "alphaMode": mode,
            "extras": {"native_material": preset, "native_additive": preset == 2},
        }
        if preset == 2:
            data["extensions"] = {"KHR_materials_unlit": {}}
        if mode == "MASK":
            data["alphaCutoff"] = 0.5
        if secondary:
            data["extras"]["native_secondary_ground"] = True
        self.materials[key] = self.document.append("materials", data)
        return self.materials[key]


def triangle_indices(count):
    for end in range(2, count):
        yield (end - 1, end - 2, end) if end % 2 else (end - 2, end - 1, end)


def continue_undermill_brick_uv(strips, points):
    """Continue the upper brick mapping down the adjacent two-unit strip."""
    anchors = [(points[vertex], u, v) for vertex, _, u, v in strips[3][2]]
    left, right = (min(anchors, key=lambda row: row[0][0]), max(anchors, key=lambda row: row[0][0]))
    bottom, top = (min(anchors, key=lambda row: row[0][1]), max(anchors, key=lambda row: row[0][1]))
    u_scale = (right[1] - left[1]) / (right[0][0] - left[0][0])
    v_scale = (top[2] - bottom[2]) / (top[0][1] - bottom[0][1])
    for index, (vertex, argb, _, _) in enumerate(strips[4][2]):
        x, y, _ = points[vertex]
        strips[4][2][index] = (vertex, argb,
                               left[1] + (x - left[0][0]) * u_scale,
                               bottom[2] + (y - bottom[0][1]) * v_scale)


def ground_primitives(document, section, mesh, textures, materials, use_cull, *,
                      overlay=None, repair_brick=False):
    points = [row[:3] for row in struct.iter_unpack("<4f", section.vertices)]
    groups = defaultdict(lambda: ([], [], [], []))
    stride = 16 if mesh.version >= 2 else 20
    culling = list(materials.ground_cull_recipes(section)) if use_cull else [0] * len(section.strips)
    preset = materials.ground_material(section)
    faces = 0
    issues = []
    strips = [
        (struct.unpack_from("<H", header, 4)[0], corners,
         [struct.unpack_from("<IIff", corners, offset) for offset in range(0, len(corners), stride)])
        for header, corners in section.strips
    ]
    if repair_brick:
        continue_undermill_brick_uv(strips, points)
    overlay_culling = list(materials.ground_cull_recipes(section)) if overlay and overlay[1] else None
    for strip_index, (texture_index, corners, rows) in enumerate(strips):
        invalid = {i for i, (_, _, u, v) in enumerate(rows) if not (math.isfinite(u) and math.isfinite(v))}
        # Strip bridges can reuse the same indexed corner as degenerate padding.
        triangles = [face for face in triangle_indices(len(rows)) if len({rows[index][0] for index in face}) == 3]
        if invalid:
            samples = sorted({
                (points[vertex], (u, v))
                for texture, _, candidates in strips if texture == texture_index
                for vertex, _, u, v in candidates if math.isfinite(u) and math.isfinite(v)
            })
            issues.append({
                "strip": strip_index, "texture_index": texture_index, "omitted_triangles": [],
                "repaired_triangles": [face for face in triangles if invalid.intersection(face)],
                "invalid_uv_words": [
                    {"corner": i, "vertex": rows[i][0], "bits": struct.unpack_from("<2I", corners, i * stride + 8)}
                    for i in sorted(invalid)
                ],
            })
        if not triangles:
            continue
        passes = [textures.material(mesh.textures[texture_index], preset, bool(culling[strip_index]))]
        secondary = struct.unpack_from("<H", section.strips[strip_index][0], 6)[0]
        if overlay and secondary != 0xffff and source_texture_name(mesh.textures[secondary][0]) == overlay[0]:
            cull = overlay_culling is not None and bool(overlay_culling[strip_index])
            passes.append(textures.material(mesh.textures[secondary], 1, cull, secondary=True))
        strip_points = []
        strip_uv = []
        strip_colors = []
        for index, (vertex, argb, u, v) in enumerate(rows):
            point = points[vertex]
            strip_points.append(point)
            strip_uv.append(repair_uv(point, (u, v), samples) if index in invalid else (u, v))
            strip_colors.append(rgba(argb))
        for material in passes:
            positions, uv, color, index_rows = groups[material]
            first_index = len(positions)
            positions.extend(strip_points)
            uv.extend(strip_uv)
            color.extend(strip_colors)
            for face in triangles:
                index_rows.extend(first_index + index for index in face)
        faces += len(triangles) * len(passes)
    primitives = []
    for material, (positions, uv, color, index_rows) in groups.items():
        if not index_rows:
            continue
        primitives.append(
            {
                "attributes": {
                    "POSITION": document.accessor(positions, "VEC3", target=34962, bounds=True),
                    "TEXCOORD_0": document.accessor(uv, "VEC2", target=34962),
                    "COLOR_0": document.accessor(
                        color, "VEC4", component=5121, target=34962, normalized=True
                    ),
                },
                "indices": document.accessor(
                    index_rows, "SCALAR", component=5123 if len(positions) <= 65536 else 5125, target=34963
                ),
                "material": material,
                "mode": 4,
            }
        )
    return primitives, faces, issues


def read_entries(payload, count):
    if len(payload) != count * 64:
        raise ValueError("LPTS count and size disagree")
    rows = []
    for index, matrix in enumerate(struct.iter_unpack("<16f", payload)):
        if not all(map(math.isfinite, matrix)):
            raise ValueError(f"Invalid LPTS basis {index}")
        rows.append({
            "id": f"lpts_{index:04d}",
            "index": index,
            "matrix": matrix,
            "position": matrix[12:15],
            "forward": matrix[8:11],
            "native_yaw": math.atan2(matrix[8], matrix[10]),
        })
    return rows


def text_entries(payload, count):
    at = 0
    out = []
    for _ in range(count):
        length = struct.unpack_from("<H", payload, at)[0]
        at += 2
        data = payload[at:at + length]
        if len(data) != length:
            raise ValueError("TEXT string is truncated")
        out.append(data.rstrip(b"\0").decode("cp1252", errors="replace"))
        at += length
    padding = payload[at:]
    if padding and (len(padding) != -at % 4 or any(padding)):
        raise ValueError("TEXT data exceeds declared strings and four-byte padding")
    return out


def path_entries(payload, count):
    at = 0
    out = []
    for index in range(count):
        size = struct.unpack_from("<I", payload, at)[0]
        at += 4
        item = payload[at:at + size]
        if len(item) != size or len(item) < 44:
            raise ValueError("WPTS record is truncated")
        points = struct.unpack_from("<I", item)[0]
        if size != 44 + points * 16:
            raise ValueError("WPTS count and size disagree")
        start = struct.unpack_from("<3f", item, 4)
        deltas = []
        words = []
        position = start
        absolute = [start]
        for x, y, z, word in struct.iter_unpack("<3fI", item[44:]):
            delta = (x, y, z)
            if not all(map(math.isfinite, delta)):
                raise ValueError(f"WPTS path {index} has a non-finite XYZ delta")
            deltas.append(delta)
            words.append(word)
            position = tuple(
                struct.unpack("<f", struct.pack("<f", a + b))[0]
                for a, b in zip(position, delta)
            )
            absolute.append(position)
        out.append({
            "id": f"wpts_{index:04d}",
            "header": item[:44].hex(),
            "base": start,
            "points": absolute,
            "point_deltas": deltas,
            "point_words": words,
        })
        at += size
    if at != len(payload):
        raise ValueError("WPTS stream has trailing data")
    return out


def split_level_text(entries):
    """Retain structural TEXT entries and move prose while preserving source ordinals."""
    structural = list(entries)
    prose = {}
    for offset, text in enumerate(entries):
        if (not text or text.upper() == "NULL" or re.fullmatch(r"\d[\d;]*", text)
                or re.search(r"\.(?:dsk|skl|r2|d2|wav)$", text, re.IGNORECASE)):
            continue
        prose[str(offset + 1)] = text
        structural[offset] = ""
    return structural, prose


def write_level(game, key, texture_db, readers, output, localization_output):
    ffdeep, fftool, ffworld, materials = readers
    from models import resolve_asset

    path = resolve_asset(game / "Levels", f"{key}.lpc")
    raw = path.read_bytes()
    source_hash = hashlib.sha256(raw).hexdigest()
    chunks = fftool.read_lpc(raw)
    table = {tag.decode("ascii"): (count, payload) for tag, count, payload in chunks}
    mesh = ffdeep.read_pgms(table["PGMS"][1])
    document = Document()
    texture_store = TextureStore(document, output, texture_db, materials.decode_texture)
    sections = []
    collisions = []
    render_triangles = 0
    render_issues = []
    special_cull = {
        "newyk_l1": {98, 99, 101, 119, 222, 223, 224, 225, 441, 444, 475},
        "newyk_l3": {128, 234},
    }.get(key, set())
    for section_kind, ground in (("static", mesh.static_sections), ("dynamic", mesh.dynamic_sections)):
        for index, section in enumerate(ground):
            section_id = f"{section_kind}_{index:04d}"
            matrix = struct.unpack_from("<16f", section.prefix, 4)
            flags = struct.unpack_from("<I", section.prefix, 212)[0]
            if not all(map(math.isfinite, matrix)):
                raise ValueError(f"Non-finite section transform {section_id}")
            if (matrix[3], matrix[7], matrix[11], matrix[15]) != (0, 0, 0, 1):
                raise ValueError(f"Non-affine section transform {section_id}")
            dynamic = section_kind == "dynamic"
            undermill_static = key == "homew_l1" and not dynamic
            overlay = UNDERMILL_SECONDARY.get(index) if undermill_static else None
            if key == "dam_l1" and not dynamic:
                overlay = COMPOUND_SECONDARY.get(index)
            primitives, triangle_count, section_issues = ground_primitives(
                document, section, mesh, texture_store, materials, not dynamic and index in special_cull,
                overlay=overlay,
                repair_brick=undermill_static and index in (138, 139),
            )
            render_issues.extend({"section_id": section_id, **issue} for issue in section_issues)
            metadata = {"id": section_id, "node": section_id, "index": index, "dynamic": dynamic,
                        "matrix": matrix, "flags": flags, "render_triangles": triangle_count}
            node = {"name": section_id, "matrix": matrix, "extras": {"section_id": section_id, "dynamic": dynamic}}
            if primitives:
                node["mesh"] = document.append("meshes", {"name": section_id, "primitives": primitives})
            document.node(**node)
            if section.collision:
                col = ffworld.decode_collision(section.collision)
                faces = [(*face[:3], face[8]) for face in col.faces]
                collisions.append(
                    {
                        "id": section_id,
                        "index": index,
                        "dynamic": dynamic,
                        "matrix": matrix,
                        "vertices": [vertex[:3] for vertex in col.vertices],
                        "faces": faces,
                    }
                )
                metadata["collision_faces"] = len(faces)
            sections.append(metadata)
            render_triangles += triangle_count

    entries = read_entries(table["LPTS"][1], table["LPTS"][0]) if "LPTS" in table else []
    placements = []
    if "APOS" in table:
        for row in ffdeep.read_apos(table["APOS"][1], table["APOS"][0]):
            parent = row["parent"]
            placements.append({
                **row,
                **ffdeep.placement_parameters(row),
                "id": f"apos_{row['index']:04d}",
                "parent_key": f"apos_{parent:04d}" if parent is not None else None,
            })
    scripts = []
    if "SCPT" in table:
        for index, script in enumerate(ffdeep.read_scpt(table["SCPT"][1], table["SCPT"][0])):
            scripts.append({
                "id": f"scpt_{index:04d}",
                "index": index,
                "last_frame": script.last_frame,
                "commands": script.commands,
            })
    document.write(output / "level.gltf")
    stats = {
        "render_triangles": render_triangles,
        "collision_faces": sum(len(col["faces"]) for col in collisions),
        "entries": len(entries),
        "placements": len(placements),
        "scripts": len(scripts),
        "omitted_render_triangles": sum(len(issue["omitted_triangles"]) for issue in render_issues),
        "repaired_render_triangles": sum(len(issue["repaired_triangles"]) for issue in render_issues),
    }
    structural_text, legacy_prose = split_level_text(
        text_entries(table["TEXT"][1], table["TEXT"][0]) if "TEXT" in table else []
    )
    if legacy_prose:
        legacy_path = localization_output / "legacy_text" / f"{key}.en.json"
        legacy_path.parent.mkdir(parents=True, exist_ok=True)
        replace_json(legacy_path, {"level_key": key, "locale": "en", "entries": legacy_prose})
    write_json(
        output / "scene.json",
        {
            "format": "prototype.level.v1",
            "level_key": key,
            "source": {"path": path.relative_to(game).as_posix(), "sha256": source_hash},
            "matrix_convention": MATRIX_DESCRIPTION,
            "chunks": [{"tag": tag.decode("ascii"), "count": count, "bytes": len(payload)}
                       for tag, count, payload in chunks],
            "entries": entries,
            "placements": placements,
            "scripts": scripts,
            "script_command_fields": ["frame", "message", "argument", "target_index", "selector"],
            "sections": sections,
            "render_issues": render_issues,
            "text": structural_text,
            "paths": [path for tag, count, payload in chunks if tag == b"WPTS"
                      for path in path_entries(payload, count)],
            "texture_animations": [
                {"header": list(struct.unpack("<3I", header)),
                 "frame_indices": [frame for frame, in struct.iter_unpack("<I", frames)]}
                for header, frames in mesh.animated_textures
            ],
            "stats": stats,
        },
    )
    write_json(output / "collision.json", {
        "format": "prototype.collision.v1",
        "level_key": key,
        "source_sha256": source_hash,
        "matrix_convention": MATRIX_DESCRIPTION,
        "sections": collisions,
        "masks": {"physical_body": 0x400, "camera_clip": 0x100},
        "coordinates": "section_local; apply column-major section matrix",
        "face_fields": ["first", "second", "third", "header_flags"],
    })
    return stats


def publish(output, exporter):
    output.parent.mkdir(parents=True, exist_ok=True)
    if output.is_symlink():
        raise ValueError(f"Refusing symlink output {output}")
    with TemporaryDirectory(prefix=".prototype-build-", dir=output.parent) as staging_folder:
        staging = Path(staging_folder) / "next"
        staging.mkdir()
        result = exporter(staging)
        previous = Path(staging_folder) / "previous"
        if output.exists():
            for import_file in output.rglob("*.import"):
                relative = import_file.relative_to(output)
                if (staging / relative.with_suffix("")).is_file() and not import_file.is_symlink():
                    shutil.copyfile(import_file, staging / relative)
            output.rename(previous)
        try:
            staging.rename(output)
        except OSError:
            if previous.exists():
                previous.rename(output)
            raise
        return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-project", type=Path, required=True, help="project containing the format readers")
    parser.add_argument("--game-dir", type=Path, required=True, help="user-supplied asset root")
    parser.add_argument("--level", action="append", help="LPC filename stem, repeatable")
    level_selection = parser.add_mutually_exclusive_group()
    level_selection.add_argument("--all-levels", action="store_true", help="export all LPCs in the Levels directory")
    level_selection.add_argument("--missing-levels", action="store_true", help="export available LPCs with no published scene")
    parser.add_argument("--index-only", action="store_true", help="rebuild the inventory without converting assets")
    parser.add_argument("--player", nargs="?", const=0, action="append", type=int,
                        help="export the player SKL by native character index; defaults to 0")
    parser.add_argument("--player-variant", type=int, choices=range(4), default=0,
                        help="choose the source character variant table when exporting player models")
    parser.add_argument("--model", action="append", help="PML path relative to the models directory")
    parser.add_argument("--all-models", action="store_true", help="convert all supplied PMLs")
    parser.add_argument("--skeleton", action="append", help="SKL path relative to the Skeletons directory")
    parser.add_argument("--cinematic-skeletons", action="append",
                        help="convert the SKL inventory of an exported cinematic level")
    parser.add_argument("--audio", action="store_true", help="convert samples and music")
    parser.add_argument("--srf", action="append", help="limit audio to a named SRF bank, repeatable")
    parser.add_argument("--no-music", action="store_true", help="skip Ogg assembly when using --audio")
    parser.add_argument("--localization", action="store_true", help="convert LNG and FPP tables")
    parser.add_argument("--output", type=Path, default=PROJECT / "generated")
    parser.add_argument("--localization-output", type=Path, help="directory for localized text")
    args = parser.parse_args()
    game = args.game_dir.resolve(strict=True)
    output = args.output.absolute()
    localization_output = args.localization_output or (
        PROJECT / "localization" if output.resolve() == PROJECT / "generated" else output / "localization"
    )
    if output.resolve().is_relative_to(game) or localization_output.resolve().is_relative_to(game):
        parser.error("the output must be outside the resource source")
    localization_manifest = localization_output / "imported/manifest.json"
    default_levels = ["homew_l1"] if not any((args.player, args.model, args.audio, args.srf, args.localization, args.all_models, args.skeleton, args.cinematic_skeletons)) else []
    if args.index_only:
        index_output(output, args.source_project.resolve(strict=True), localization_manifest)
        return
    if args.all_levels or args.missing_levels:
        available = [path.stem.casefold() for path in (game / "Levels").iterdir()
                     if path.suffix.casefold() == ".lpc"]
        if args.missing_levels:
            available = [key for key in available if not (output / key / "scene.json").is_file()]
        levels = list(dict.fromkeys([*(args.level or []), *sorted(available)]))
    else:
        levels = list(dict.fromkeys(args.level if args.level is not None else default_levels))
    if any(not NAME.fullmatch(key) for key in levels):
        parser.error("unsupported LPC filename stem")
    readers = load_readers(args.source_project.resolve(strict=True))
    texture_db = readers[1].read_tdb((game / "texdb.tdb").read_bytes()) if any((levels, args.player, args.model, args.all_models, args.skeleton, args.cinematic_skeletons)) else None
    unresolved_levels = {}
    for key in levels:
        target = output / key
        try:
            stats = publish(target, lambda staging: write_level(
                game, key, texture_db, readers, staging, localization_output
            ))
        except (OSError, ValueError, KeyError, struct.error) as error:
            if not (args.all_levels or args.missing_levels):
                raise
            unresolved_levels[key] = str(error)
            print(f"{target}: {error}", file=sys.stderr)
            continue
        print(f"{target} {stats}")
    if args.all_levels or args.missing_levels:
        write_json(output / "level_export_issues.json", unresolved_levels)
    if args.player:
        from models import write_players
        target = output / "player"
        if args.player_variant:
            target /= f"variants/{args.player_variant}"
        stats = publish(
            target,
            lambda staging: write_players(
                game, args.source_project, args.player, texture_db, readers, TextureStore, staging, args.player_variant
            ),
        )
        print(f"{target} {stats}")
    if args.model or args.all_models:
        from models import write_models
        references = set(args.model or ())
        if args.all_models:
            references.update(
                path.relative_to(game / "models").as_posix()
                for path in (game / "models").rglob("*") if path.suffix.casefold() == ".pml"
            )
        target = output / "models"
        stats = publish(
            target,
            lambda staging: write_models(
                game, references, texture_db, readers, TextureStore, staging, continue_on_error=args.all_models
            ),
        )
        print(f"{target} {stats}")
    if args.skeleton or args.cinematic_skeletons:
        from models import cinematic_skeleton_references, write_skeletons
        cinematic_keys = args.cinematic_skeletons or []
        if any(not NAME.fullmatch(key) for key in cinematic_keys):
            parser.error("unsupported cinematic level key")
        references, bindings = cinematic_skeleton_references(output, cinematic_keys)
        references.update(args.skeleton or [])
        target = output / "skeletons"
        stats = publish(target, lambda staging: write_skeletons(
            game, args.source_project, references, bindings, texture_db, readers, TextureStore, staging
        ))
        print(f"{target} {stats}")
    if args.audio or args.srf:
        from media import write_audio
        target = output / "audio"
        stats = publish(target, lambda staging: write_audio(
            game, readers, staging, music_enabled=not args.no_music, banks_selected=args.srf
        ))
        print(f"{target} {stats}")
    if args.localization:
        from media import write_catalogs
        target = localization_output / "imported"
        stats = publish(target, lambda staging: write_catalogs(game, readers, staging))
        output.mkdir(parents=True, exist_ok=True)
        print(f"{target} {stats}")
    index_output(output, args.source_project.resolve(strict=True), localization_manifest)
    return 1 if unresolved_levels else 0


if __name__ == "__main__":
    raise SystemExit(main())
