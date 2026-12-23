"""Convert PML geometry and rigid SKL frames into editable glTF skins and clips."""

import hashlib
import json
import math
import shutil
import struct
from pathlib import PurePosixPath

from compact_enemy_meshes import compact_enemy_glb
from gltf import Document, repair_uv, write_json


CHANGER_GLASS_MODELS = {"changesp2.pml", "changesp3.pml"}
CHANGER_FRAME_AND_PORTRAITS = {
    "changebit.pml",
    "overlays/bungalow.pml",
    "overlays/chang.pml",
    "overlays/juliette.pml",
    "overlays/rico.pml",
    "overlays/roofus.pml",
    "overlays/tweek.pml",
}


def resolve_asset(root, reference):
    parts = PurePosixPath(reference.replace("\\", "/")).parts
    if not parts or any(part in ("..", "/", ".") for part in parts):
        raise ValueError(f"Unsafe asset reference {reference}")
    resolved = root
    for part in parts:
        matches = [candidate for candidate in resolved.iterdir() if candidate.name.casefold() == part.casefold()]
        if len(matches) != 1:
            raise ValueError(f"Missing or ambiguous asset reference {reference}")
        resolved = matches[0]
    if not resolved.is_file() or not resolved.resolve().is_relative_to(root.resolve()):
        raise ValueError(f"Asset path escapes the source root: {reference}")
    return resolved


def rotation_quaternion(basis):
    # Matrix elements are named by row then column. The recovered bases are columns.
    m00, m10, m20 = basis[0]
    m01, m11, m21 = basis[1]
    m02, m12, m22 = basis[2]
    trace = m00 + m11 + m22
    if trace > 0.0:
        size = math.sqrt(trace + 1.0) * 2.0
        quaternion = ((m21 - m12) / size, (m02 - m20) / size, (m10 - m01) / size, size / 4.0)
    elif m00 > m11 and m00 > m22:
        size = math.sqrt(1.0 + m00 - m11 - m22) * 2.0
        quaternion = (size / 4.0, (m01 + m10) / size, (m02 + m20) / size, (m21 - m12) / size)
    elif m11 > m22:
        size = math.sqrt(1.0 + m11 - m00 - m22) * 2.0
        quaternion = ((m01 + m10) / size, size / 4.0, (m12 + m21) / size, (m02 - m20) / size)
    else:
        size = math.sqrt(1.0 + m22 - m00 - m11) * 2.0
        quaternion = ((m02 + m20) / size, (m12 + m21) / size, size / 4.0, (m10 - m01) / size)
    length = math.sqrt(sum(value * value for value in quaternion))
    return tuple(value / length for value in quaternion)



def animated_pose(ffdeep, raw, bind_basis):
    try:
        origin, basis, scale = ffdeep.bone_basis(raw)
        return origin, rotation_quaternion(basis), scale, False
    except ValueError:
        # The source pose transform retains zero axes instead of normalizing
        # them to a replacement. TRS with zero scale expresses that same map.
        origin = raw[:3]
        end = raw[4:7]
        guide = raw[8:11]
        up_raw = tuple(b - a for a, b in zip(origin, end))
        length = math.sqrt(ffdeep.dot(up_raw, up_raw))
        if length <= 1.0e-10:
            return origin, rotation_quaternion(bind_basis), (0.0, 0.0, 0.0), True
        up = tuple(value / length for value in up_raw)
        cross = ffdeep.cross(up, guide)
        if math.sqrt(ffdeep.dot(cross, cross)) > 1.0e-10:
            raise
        # The collapsed X/Z axes have no spatial effect. Keep their orientation
        # tied to the bind frame so animation quaternions remain well-defined.
        hint = min((bind_basis[0], bind_basis[2]), key=lambda axis: abs(ffdeep.dot(axis, up)))
        projected = ffdeep.dot(hint, up)
        right = ffdeep.normalized(tuple(a - projected * b for a, b in zip(hint, up)))
        forward = ffdeep.normalized(ffdeep.cross(right, up))
        return origin, rotation_quaternion((right, up, forward)), (0.0, raw[13], 0.0), True

def inverted_bind(origin, basis, scale):
    if any(abs(value) < 1.0e-10 for value in scale):
        raise ValueError("SKL bind pose contains a zero scale")
    axis_rows = [tuple(value / factor for value in axis) for axis, factor in zip(basis, scale)]
    out = []
    for column in range(3):
        out.extend(axis[column] for axis in axis_rows)
        out.append(0.0)
    out.extend(-sum(a * b for a, b in zip(axis, origin)) for axis in axis_rows)
    return (*out, 1.0)


def strip_indices(rows):
    indices = []
    for i in range(2, len(rows)):
        ordered = (i - 1, i - 2, i) if i % 2 else (i - 2, i - 1, i)
        if len({rows[index][2] for index in ordered}) >= 3:
            indices.extend(ordered)
    return indices


def write_skin_mesh(document, skeleton, textures, material_reader, texture_overrides, selected_groups=None):
    groups = []
    render_issues = []
    bone_count = len(skeleton.bones) // 64
    points = []
    for group_index, group in enumerate(skeleton.groups):
        primitives = []
        groups.append(primitives)
        if not group or (selected_groups is not None and group_index not in selected_groups):
            continue
        batch = group[0]
        source = list(struct.iter_unpack("<8f", batch.vertices))
        owners = [bone for bone, (count,) in enumerate(struct.iter_unpack("<I", batch.bone_vertex_counts))
                  for _ in range(count)]
        if len(owners) != len(source) or any(bone >= bone_count for bone in owners):
            raise ValueError("SKL skin assignment count")
        for primitive_index, (texture_index, corners) in enumerate(batch.primitives):
            rows = list(struct.iter_unpack("<ffI", corners))
            indices = strip_indices(rows)
            invalid = {i for i, (u, v, _) in enumerate(rows) if not math.isfinite(u) or not math.isfinite(v)}
            if invalid:
                valid_indices = []
                for offset in range(0, len(indices), 3):
                    triangle = indices[offset:offset + 3]
                    if invalid.intersection(triangle):
                        render_issues.append({
                            "group": group_index, "primitive": primitive_index, "triangle": offset // 3,
                            "native_uv_words": [struct.unpack_from("<2I", corners, i * 12) for i in triangle],
                            "source_vertices": [rows[i][2] for i in triangle],
                        })
                    else:
                        valid_indices.extend(triangle)
                used = sorted(set(valid_indices))
                remap = {source: current for current, source in enumerate(used)}
                rows = [rows[i] for i in used]
                indices = [remap[i] for i in valid_indices]
            if not indices:
                continue
            positions = [source[index][:3] for _, _, index in rows]
            uv = [(u, v) for u, v, _ in rows]
            joints = [(owners[index], 0, 0, 0) for _, _, index in rows]
            points.extend(positions)
            native_material = material_reader.skl_material(batch, primitive_index)
            material = textures.material(
                texture_overrides.get(texture_index, skeleton.textures[texture_index]), native_material & 3,
                forced_mask=bool(native_material & 8)
            )
            primitives.append({
                "attributes": {
                    "POSITION": document.accessor(positions, "VEC3", target=34962, bounds=True),
                    "TEXCOORD_0": document.accessor(uv, "VEC2", target=34962),
                    "JOINTS_0": document.accessor(joints, "VEC4", component=5123, target=34962),
                    "WEIGHTS_0": document.accessor([(1.0, 0.0, 0.0, 0.0)] * len(rows), "VEC4", target=34962),
                },
                "indices": document.accessor(
                    indices, "SCALAR", component=5123 if len(rows) <= 65536 else 5125, target=34963
                ),
                "material": material,
                "mode": 4,
            })
    if not points:
        raise ValueError("SKL first LOD contains no triangles")
    bounds = {"min": [min(axis) for axis in zip(*points)], "max": [max(axis) for axis in zip(*points)]}
    return groups, bounds, render_issues


def append_motion(document, name, pose_frames, joints, seconds, loop):
    samplers = []
    channels = []
    input_accessor = document.accessor(seconds, "SCALAR", bounds=True)
    for joint_index, node in enumerate(joints):
        transforms = [frame[joint_index] for frame in pose_frames]
        rotations = []
        for translation, rotation, scale in transforms:
            if rotations and sum(a * b for a, b in zip(rotation, rotations[-1])) < 0.0:
                rotation = tuple(-value for value in rotation)
            rotations.append(rotation)
        properties = {
            "translation": [item[0] for item in transforms],
            "rotation": rotations,
            "scale": [item[2] for item in transforms],
        }
        for target, values in properties.items():
            if all(value == values[0] for value in values[1:]):
                # Keep one sample so a constant frame still overrides its rest pose.
                constant_time = document.accessor([0.0], "SCALAR", bounds=True)
                selected = values[:1]
            else:
                constant_time = input_accessor
                selected = values
            output = document.accessor(selected, "VEC4" if target == "rotation" else "VEC3")
            channels.append({"sampler": len(samplers), "target": {"node": node, "path": target}})
            samplers.append({"input": constant_time, "output": output, "interpolation": "LINEAR"})
    document.append("animations", {
        "name": name, "samplers": samplers, "channels": channels, "extras": {"loop": loop},
    })


def write_players(game, source_project, indexes, database, readers, texture_store, folder, variant=0):
    metadata_path = source_project / "reversed-game/reports/player-animation-metadata.json"
    metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
    by_index = {item["character_index"]: item for item in metadata["players"]}
    if variant:
        from ffplayer_animation import executable_reader

        reader = executable_reader((game / "furfighters.exe").read_bytes())
        for index, profile in by_index.items():
            source = reader(0x5A8120 + index * 24 + variant * 0x90, 24)
            profile["skeleton_path"] = source.split(b"\0", 1)[0].decode("ascii")
    results = []
    for index in sorted(set(indexes)):
        if index not in by_index:
            raise ValueError(f"Unsupported player index {index}")
        profile = by_index[index]
        path = resolve_asset(game / "Skeletons", profile["skeleton_path"])
        key = path.stem.casefold()
        asset_dir = folder if index == 0 and not variant else folder / key
        asset_dir.mkdir(exist_ok=True)
        record = write_player_model(
            game, path, key, profile, metadata["nominal_time_units_per_second"],
            database, readers, texture_store, asset_dir,
        )
        record["path"] = (asset_dir / f"{key}.glb").relative_to(folder).as_posix()
        results.append(record)
    write_json(folder / "manifest.json", {"format": "prototype.player_manifest.v1", "variant": variant, "players": results})
    return {result["key"]: len(result["clips"]) for result in results}


def write_player_model(game, path, key, profile, units_per_second, database, readers, texture_store, folder,
                       preserve_mesh_groups=False, source_overrides=None, selected_groups=None):
    ffdeep, _, _, materials = readers
    raw = path.read_bytes()
    skeleton = ffdeep.read_skl(raw)
    document = Document()
    textures = texture_store(document, folder, database, materials.decode_texture, embed=True)
    source_overrides = source_overrides or {}
    texture_overrides = {index: data[1:] for index, data in source_overrides.items()}
    if selected_groups is not None and any(index not in range(len(skeleton.groups)) for index in selected_groups):
        raise ValueError("SKL requested group index out of range")
    groups, bounds, render_issues = write_skin_mesh(
        document, skeleton, textures, materials, texture_overrides, selected_groups
    )

    inverse_binds = []
    joints = []
    bind_axes = []
    collapsed_frames = {}
    for i, row in enumerate(struct.iter_unpack("<16f", skeleton.bones)):
        origin, basis, scale = ffdeep.bone_basis(row)
        inverse_binds.append(inverted_bind(origin, basis, scale))
        bind_axes.append(basis)
        joints.append(document.node(
            root=False, name=f"joint_{i:02d}", translation=origin,
            rotation=rotation_quaternion(basis), scale=scale,
        ))
    root = document.node(name=f"{key}_rig", children=joints)
    bind = document.accessor(inverse_binds, "MAT4")
    skin = document.append("skins", {"joints": joints, "skeleton": root, "inverseBindMatrices": bind})
    if preserve_mesh_groups:
        for i, primitives in enumerate(groups):
            if not primitives:
                continue
            name = f"SourceGroup{i:02d}"
            mesh_index = document.append("meshes", {"name": name, "primitives": primitives})
            document.node(name=name, mesh=mesh_index, skin=skin)
    else:
        primitives = [primitive for group in groups for primitive in group]
        mesh_index = document.append("meshes", {"name": key, "primitives": primitives})
        document.node(name=f"{key}_mesh", mesh=mesh_index, skin=skin)

    roles_by_clip = {}
    for role, source_role in profile["roles"].items():
        roles_by_clip.setdefault(source_role["clip"], []).append(role)
    pose_cache = {}

    def frame_pose(index):
        if index not in pose_cache:
            converted = []
            for joint, row in enumerate(ffdeep.decode_pose(skeleton, index)):
                origin, rotation, scale, collapsed = animated_pose(ffdeep, row, bind_axes[joint])
                converted.append((origin, rotation, scale))
                if collapsed:
                    collapsed_frames.setdefault(index, []).append(joint)
            pose_cache[index] = converted
        return pose_cache[index]

    clips = []
    for i, (flags, payload) in enumerate(skeleton.clips):
        samples = list(struct.iter_unpack("<II", payload))
        roles = roles_by_clip.get(i, [])
        names = roles if roles else [f"clip_{i:02d}"]
        loop = bool(flags & 1)
        frames = [frame for frame, _ in samples]
        if not frames:
            clips.append({
                "source_index": i, "flags": flags, "loop": loop, "samples": [],
                "animation_names": [], "source_unavailable": "No pose samples in the SKL clip",
            })
            continue
        if loop:
            frames.append(frames[0])
        if len(frames) < 2:
            frames.append(frames[0])
        fps = units_per_second
        time = [frame / fps for frame in range(len(frames))]
        poses = [frame_pose(frame) for frame in frames]
        for name in names:
            append_motion(document, name, poses, joints, time, loop)
        clips.append({
            "source_index": i,
            "flags": flags,
            "loop": loop,
            "samples": samples,
            "animation_names": names,
            "samples_per_second": fps,
            "gltf_duration": time[-1],
        })
    model_file = folder / f"{key}.glb"
    document.write(model_file)
    source_path = path.relative_to(game)
    family = tuple(part.casefold() for part in source_path.parts[:2])
    if family in {("skeletons", "enemies"), ("skeletons", "bosses"), ("skeletons", "creatures"),
                  ("skeletons", "player")}:
        compact_enemy_glb(model_file)
    record = {
        "format": "prototype.player.v1",
        "key": key,
        "source_path": source_path.as_posix(),
        "source_sha256": hashlib.sha256(raw).hexdigest(),
        "character_index": profile["character_index"],
        "matrix_convention": "unscaled_native_xyz; +Y up; absolute source joints rooted under one node",
        "bounds": bounds,
        "source_bounds": struct.unpack("<6f", skeleton.bounds),
        "joints": len(joints),
        "roles": profile["roles"],
        "clips": clips,
        "collapsed_source_axes_by_frame": collapsed_frames,
    }
    if selected_groups is not None:
        record["source_mesh_groups"] = list(selected_groups)
    if source_overrides:
        record["source_texture_overrides"] = {index: data[0] for index, data in source_overrides.items()}
    if render_issues:
        record["render_issues"] = render_issues
    write_json(folder / f"{key}.json", record)
    return record


def write_models(game, references, database, readers, texture_store, folder, *, continue_on_error=False):
    _, fftool, _, materials = readers
    output_entries = []
    unresolved = []
    for reference in sorted(set(references)):
        path = resolve_asset(game / "models", reference)
        if path.suffix.casefold() != ".pml":
            raise ValueError(f"Not a PML model: {reference}")
        relative = path.relative_to(game / "models")
        key = "-".join(part.lower() for part in relative.with_suffix("").parts)
        model_dir = folder / key
        model_dir.mkdir()
        try:
            result = write_model_file(game, path, key, database, fftool, materials, texture_store, model_dir)
        except (ValueError, IndexError, OSError) as error:
            if not continue_on_error:
                raise
            shutil.rmtree(model_dir)
            unresolved.append({"source_path": path.relative_to(game).as_posix(), "reason": str(error)})
            continue
        result["file"] = (model_dir / f"{key}.glb").relative_to(folder).as_posix()
        output_entries.append(result)
    write_json(folder / "manifest.json", {
        "format": "prototype.models.v1", "models": output_entries, "unresolved": unresolved,
    })
    return {"models": len(output_entries), "unresolved": len(unresolved)}


def write_model_file(game, path, key, database, fftool, materials, texture_store, model_dir):
    raw = path.read_bytes()
    model = fftool.read_pml(raw)
    source_model = path.relative_to(game / "models").as_posix().casefold()
    changer_glass = source_model in CHANGER_GLASS_MODELS
    # Culling keeps both the near half of the inward-wound shell and the back
    # of the frame from covering the portrait.
    cull = changer_glass or source_model in CHANGER_FRAME_AND_PORTRAITS
    document = Document()
    textures = texture_store(document, model_dir, database, materials.decode_texture, embed=True)
    primitives = []
    render_issues = []
    for group_index, (flags, batches) in enumerate(model.groups):
        native_style = materials.pml_material(flags)
        for batch_index, (texture_index, packed_vertices, packed_triangles) in enumerate(batches):
            rows = list(struct.iter_unpack("<8f", packed_vertices))
            triangles = list(struct.iter_unpack("<3H", packed_triangles))
            if not rows or not triangles:
                continue
            invalid = {i for i, row in enumerate(rows) if not all(map(math.isfinite, row[6:8]))}
            if invalid:
                samples = sorted({
                    (row[:3], row[6:8])
                    for grouped_flags, grouped_batches in model.groups
                    if materials.pml_material(grouped_flags) == native_style
                    for texture, vertices, _ in grouped_batches if texture == texture_index
                    for row in struct.iter_unpack("<8f", vertices) if all(map(math.isfinite, row[6:8]))
                })
                render_issues.append({
                    "group": group_index, "batch": batch_index, "texture_index": texture_index,
                    "omitted_triangles": [], "reason": "Non-finite source UV",
                    "repaired_triangles": [face for face in triangles if invalid.intersection(face)],
                    "invalid_uv_words": [
                        {"vertex": i, "bits": struct.unpack_from("<2I", packed_vertices, i * 32 + 24)}
                        for i in sorted(invalid)
                    ],
                })
                for index in sorted(invalid):
                    row = rows[index]
                    rows[index] = row[:6] + repair_uv(row[:3], row[6:8], samples)
            if not triangles:
                continue
            try:
                material = textures.material(
                    model.textures[texture_index], native_style & 3, cull=cull,
                    forced_mask=bool(native_style & 8), opacity=127 / 255 if changer_glass else 1.0,
                )
            except ValueError as error:
                render_issues.append({
                    "group": group_index, "batch": batch_index, "texture_index": texture_index,
                    "omitted_triangles": triangles, "reason": str(error),
                })
                continue
            primitive = {
                "attributes": {
                    "POSITION": document.accessor([row[:3] for row in rows], "VEC3", target=34962, bounds=True),
                    "TEXCOORD_0": document.accessor([row[6:8] for row in rows], "VEC2", target=34962),
                },
                "indices": document.accessor(
                    [index for face in triangles for index in face], "SCALAR", component=5123, target=34963
                ),
                "material": material,
                "mode": 4,
            }
            if source_model == "pickups/token.pml":
                normals = [tuple(value / math.hypot(*row[3:6]) for value in row[3:6])
                           if any(row[3:6]) else (0.0, 1.0, 0.0) for row in rows]
                primitive["attributes"]["NORMAL"] = document.accessor(normals, "VEC3", target=34962)
            primitives.append(primitive)
    if not primitives:
        raise ValueError(f"PML has no renderable geometry: {path.name}")
    mesh_index = document.append("meshes", {"name": key, "primitives": primitives})
    document.node(name=key, mesh=mesh_index)
    glb = model_dir / f"{key}.glb"
    document.write(glb)
    return {
        "id": key,
        "source_path": path.relative_to(game).as_posix(),
        "source_sha256": hashlib.sha256(raw).hexdigest(),
        "primitive_count": len(primitives),
        "render_issues": render_issues,
    }


def cinematic_skeleton_references(root, levels):
    """Follow only source-authored TEXT references used by the cinematic actor factory."""
    refs = set()
    bindings = {}
    for level in levels:
        scene = json.loads((root / level / "scene.json").read_text(encoding="utf-8"))
        entries = {}
        for actor in scene["placements"]:
            model_type = actor["actor_type"] == 0x9A02
            finale_creature = level == "homew_bs" and actor["actor_type"] == 0xE195
            if not (model_type or finale_creature):
                continue
            text_index = actor["parameters"][0] - 1
            if not 0 <= text_index < len(scene["text"]):
                raise ValueError(f"{level} {actor['id']} has no assigned TEXT model")
            reference = PurePosixPath(scene["text"][text_index].replace("\\", "/"))
            if finale_creature and not actor["flags"] & 0x8000:
                reference = PurePosixPath("npc") / reference
            reference = reference.with_suffix(".skl").as_posix().casefold()
            entries[actor["id"]] = reference
            refs.add(reference)
        bindings[level] = entries
    return refs, bindings


def finale_texture_overrides(game, bindings, readers):
    """HomeW_BS shares its first name-keyed image across subsequent SKL references."""
    if "homew_bs" not in bindings:
        return {}
    ffdeep, fftool, _, _ = readers
    level = resolve_asset(game / "Levels", "homew_bs.lpc")
    ground = ffdeep.read_pgms(next(raw for tag, _, raw in fftool.read_lpc(level.read_bytes()) if tag == b"PGMS"))
    return shared_skeleton_textures(game, bindings["homew_bs"].values(), ffdeep,
                                    ("Levels/homew_bs.lpc", ground.textures))


def shared_skeleton_textures(game, references, ffdeep, initial=None):
    """Resolve a texture-6 reference through the consumer's first image per name."""
    images = {}
    overrides = {}

    def name(header):
        return header[4:36].split(b"\0")[0].decode("cp1252").casefold()

    if initial is not None:
        source, textures = initial
        for header, payload in textures:
            images.setdefault(name(header), (source, header, payload))
    for reference in dict.fromkeys(references):
        path = resolve_asset(game / "Skeletons", reference)
        model = ffdeep.read_skl(path.read_bytes())
        for index, (header, payload) in enumerate(model.textures):
            key = name(header)
            width, height, kind = struct.unpack_from("<3H", header, 36)
            previous = images.get(key)
            if kind == 6 and previous is not None:
                old_width, old_height, old_kind = struct.unpack_from("<3H", previous[1], 36)
                if (old_width, old_height) == (width, height) and old_kind in (2, 3, 4, 13, 14):
                    overrides.setdefault(reference, {})[index] = previous
            images.setdefault(key, ("Skeletons/" + reference, header, payload))
    return overrides


def write_skeletons(game, source_project, references, bindings, database, readers, texture_store, folder,
                    texture_overrides=None):
    metadata = json.loads((source_project / "reversed-game/reports/player-animation-metadata.json").read_text())
    units = metadata["nominal_time_units_per_second"]
    results = {}
    unresolved = []
    overrides = finale_texture_overrides(game, bindings, readers) if texture_overrides is None else texture_overrides
    for reference in sorted(set(references)):
        try:
            path = resolve_asset(game / "Skeletons", reference)
        except ValueError as error:
            unresolved.append({"source_path": reference, "reason": str(error)})
            continue
        key = "-".join(part.casefold() for part in path.relative_to(game / "Skeletons").with_suffix("").parts)
        staging = folder / key
        staging.mkdir()
        try:
            info = write_player_model(
                game, path, key, {"character_index": None, "roles": {}},
                units, database, readers, texture_store, staging, preserve_mesh_groups=True,
                source_overrides=overrides.get(reference),
            )
        except (ValueError, IndexError, OSError) as error:
            shutil.rmtree(staging)
            unresolved.append({"source_path": reference, "reason": str(error)})
            continue
        results[reference] = {
            "path": f"{key}/{key}.glb",
            "metadata": f"{key}/{key}.json",
            "source_sha256": info["source_sha256"],
            "clips": len(info["clips"]),
        }
    write_json(folder / "manifest.json", {
        "format": "prototype.skeletons.v1",
        "skeletons": results,
        "actor_bindings": bindings,
        "unresolved": unresolved,
    })
    return {"skeletons": len(results), "unresolved": len(unresolved)}
