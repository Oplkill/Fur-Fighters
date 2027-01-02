#!/usr/bin/env python3
"""Batch compatible surfaces within each exported skin, preserving costume boundaries."""

import argparse
from itertools import groupby
import json
from pathlib import Path
import struct
from tempfile import NamedTemporaryFile

from gltf import Document, glb_bytes

WIDTHS = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}
FORMATS = {5121: "B", 5123: "H", 5125: "I", 5126: "f"}

# Godot 4.8 generates new LODs on larger surfaces and can reorder coplanar
# details during import. These rigs need smaller runs to match the original
# renders. The limits apply only to joins, never to a source primitive.
TRIANGLE_LIMITS = {
    "head_1": 8,
    "npc-spaceduck": 8,
    "npc-vignpcbp": 8,
    "npc-general": 8,
    "npc-beetleold": 6,
}

# Repeated side-view renders of this layered boss shot differed even with
# short runs. Retain the authored surface boundaries for this rig.
PRESERVE_SURFACES = {"space_bs-clextsh1"}


def _decode_glb(path):
    binary = path.read_bytes()
    kind, version, size, json_size, json_tag = struct.unpack_from("<4sIII4s", binary)
    if kind != b"glTF" or version != 2 or size != len(binary) or json_tag != b"JSON":
        raise ValueError(f"Expected a generated GLB 2.0 file: {path}")
    data = json.loads(binary[20:20 + json_size])
    bin_size, bin_tag = struct.unpack_from("<I4s", binary, 20 + json_size)
    payload = binary[28 + json_size:]
    if bin_tag != b"BIN\0" or len(payload) != bin_size:
        raise ValueError(f"Unexpected GLB binary chunk: {path}")
    if data["asset"].get("generator") != "prototype offline interchange" or len(data["buffers"]) != 1:
        raise ValueError(f"Expected one generated prototype buffer: {path}")
    unsupported = set(data.get("extensionsUsed", ())) - {"KHR_materials_unlit"}
    if unsupported:
        raise ValueError(f"Unsupported extensions for batching: {unsupported}")
    return data, payload


def _layout(data, accessor_index):
    accessor = data["accessors"][accessor_index]
    if "sparse" in accessor:
        raise ValueError("Cannot batch sparse skin attributes")
    return accessor["type"], accessor["componentType"], accessor.get("normalized", False)


def _values(data, payload, accessor_index):
    accessor = data["accessors"][accessor_index]
    view = data["bufferViews"][accessor["bufferView"]]
    kind, component, _ = _layout(data, accessor_index)
    row = struct.Struct("<" + FORMATS[component] * WIDTHS[kind])
    if view.get("byteStride", row.size) != row.size or view.get("buffer") != 0:
        raise ValueError("Cannot batch interleaved GLB skin attributes")
    start = view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
    end = start + row.size * accessor["count"]
    if end > view.get("byteOffset", 0) + view["byteLength"]:
        raise ValueError("GLB accessor exceeds its view")
    return list(row.iter_unpack(payload[start:end]))


def _batch_key(data, primitive):
    if set(primitive) - {"attributes", "indices", "material", "mode"} or primitive.get("mode", 4) != 4:
        return None
    attributes = primitive["attributes"]
    if "JOINTS_0" not in attributes or "indices" not in primitive or "material" not in primitive:
        return None
    material = primitive["material"]
    definition = data["materials"][material]
    if definition.get("alphaMode", "OPAQUE") not in ("OPAQUE", "MASK") \
            or definition.get("extras", {}).get("native_additive", False):
        return None
    return material, tuple((name, _layout(data, accessor)) for name, accessor in sorted(attributes.items()))


def _combine(document, source, primitives, material, layout):
    arrays = {name: [] for name, _ in layout}
    indices = []
    for primitive in primitives:
        fields = primitive["attributes"]
        offset = len(arrays["POSITION"])
        count = document.data["accessors"][fields["POSITION"]]["count"]
        for name in arrays:
            rows = _values(document.data, source, fields[name])
            if len(rows) != count:
                raise ValueError("Mismatched vertex attributes")
            arrays[name].extend(rows)
        for index, in _values(document.data, source, primitive["indices"]):
            if not 0 <= index < count:
                raise ValueError("Index outside its source primitive")
            indices.append(offset + index)
    attributes = {
        name: document.accessor(arrays[name], kind, component, normalized=normalized,
                                target=34962, bounds=(name == "POSITION"))
        for name, (kind, component, normalized) in layout
    }
    index_component = 5123 if len(arrays["POSITION"]) <= 65536 else 5125
    index_accessor = document.accessor(indices, "SCALAR", index_component, target=34963)
    return {"attributes": attributes, "indices": index_accessor, "material": material, "mode": 4}


def _accessor_references(data):
    for mesh in data["meshes"]:
        for primitive in mesh["primitives"]:
            if "targets" in primitive or "extensions" in primitive:
                raise ValueError("Unexpected morph targets or primitive extensions")
            for name in primitive["attributes"]:
                yield primitive["attributes"], name
            if "indices" in primitive:
                yield primitive, "indices"
    for skin in data.get("skins", []):
        if "inverseBindMatrices" in skin:
            yield skin, "inverseBindMatrices"
    for animation in data.get("animations", []):
        for sampler in animation["samplers"]:
            yield sampler, "input"
            yield sampler, "output"


def _remap(references, records):
    used = sorted({record[field] for record, field in references})
    mapping = {index: new_index for new_index, index in enumerate(used)}
    for record, field in references:
        record[field] = mapping[record[field]]
    return [records[index] for index in used]


def _repack(data, source):
    """Drop superseded geometry while leaving live animation/texture bytes exact."""
    data["accessors"] = _remap(list(_accessor_references(data)), data["accessors"])
    views = [accessor for accessor in data["accessors"] if "bufferView" in accessor]
    views.extend(image for image in data.get("images", []) if "bufferView" in image)
    data["bufferViews"] = _remap([(record, "bufferView") for record in views], data["bufferViews"])
    buffer = bytearray()
    for view in data["bufferViews"]:
        start = view.get("byteOffset", 0)
        end = start + view["byteLength"]
        buffer.extend(b"\0" * (-len(buffer) % 4))
        view["byteOffset"] = len(buffer)
        buffer.extend(source[start:end])
    data["buffers"][0]["byteLength"] = len(buffer)
    return buffer


def _batches(data, primitives, limit):
    """Keep adjacent materials and vertex layouts together without reordering triangles."""
    for key, run in groupby(primitives, key=lambda row: _batch_key(data, row)):
        if key is None or limit is None:
            yield key, list(run)
            continue
        batch = []
        triangles = 0
        for row in run:
            count = data["accessors"][row["indices"]]["count"] // 3
            if batch and triangles + count > limit:
                yield key, batch
                batch = []
                triangles = 0
            batch.append(row)
            triangles += count
        yield key, batch


def compact_enemy_glb(path):
    """Compact a generated GLB in place and return its original and final surface counts."""
    data, source = _decode_glb(path)
    limit = TRIANGLE_LIMITS.get(path.stem)
    document = Document()
    document.data = data
    document.buffer = bytearray(source)
    skinned_meshes = {node["mesh"] for node in data["nodes"] if "mesh" in node and "skin" in node}
    before = sum(len(mesh["primitives"]) for mesh in data["meshes"])
    if path.stem in PRESERVE_SURFACES:
        return before, before
    for index in skinned_meshes:
        mesh = data["meshes"][index]
        merged = []
        # Join runs in order and leave blended surfaces individually addressable.
        for key, primitives in _batches(data, mesh["primitives"], limit):
            if key is None or len(primitives) == 1:
                merged.extend(primitives)
            else:
                merged.append(_combine(document, source, primitives, *key))
        mesh["primitives"] = merged
    after = sum(len(mesh["primitives"]) for mesh in data["meshes"])
    if before == after:
        return before, after
    compacted = glb_bytes(data, _repack(data, document.buffer))
    with NamedTemporaryFile(prefix=".skin-", dir=path.parent, delete=False) as temp:
        staging = Path(temp.name)
    try:
        staging.write_bytes(compacted)
        staging.chmod(path.stat().st_mode & 0o777)
        staging.replace(path)
    finally:
        staging.unlink(missing_ok=True)
    return before, after


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", type=Path, nargs="+")
    for path in parser.parse_args().model:
        before, after = compact_enemy_glb(path)
        print(f"{path.name}: {before} → {after} surfaces")
