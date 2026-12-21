"""Minimal glTF writer for native prototype data with no runtime dependencies."""

import json
import math
import struct
from pathlib import Path
from tempfile import NamedTemporaryFile
from itertools import chain


def write_json(path, value):
    path.write_text(
        json.dumps(value, ensure_ascii=False, allow_nan=False, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )


def repair_uv(position, uv, samples):
    """Recover missing components from finite points that use the same source texture."""
    rebuilt = list(uv)
    for axis, value in enumerate(uv):
        if math.isfinite(value):
            continue
        other = 1 - axis
        candidates = [
            (math.dist(position, point),
             abs(uv[other] - coord[other]) if math.isfinite(uv[other]) else 0.0,
             coord[axis])
            for point, coord in samples
        ]
        if not candidates:
            rebuilt[axis] = 0.0
            continue
        candidates.sort()
        if candidates[0][0] <= 1e-6:
            rebuilt[axis] = candidates[0][2]
        else:
            nearest = candidates[:4]
            weights = [1.0 / (distance * distance) for distance, _, _ in nearest]
            rebuilt[axis] = sum(weight * row[2] for weight, row in zip(weights, nearest)) / sum(weights)
    return tuple(rebuilt)


SURFACE_LIMIT = 128


def partition_meshes(data, limit=SURFACE_LIMIT):
    """Keep transforms and skins on a deterministic parent while bounding each render mesh."""
    mesh_groups = data.get("meshes", [])
    original_nodes = tuple(enumerate(data.get("nodes", [])))
    split_groups = {}
    for index, mesh in enumerate(mesh_groups[:]):
        primitives = mesh["primitives"]
        if len(primitives) <= limit:
            continue
        chunks = []
        for first in range(0, len(primitives), limit):
            part = first // limit
            chunk = {
                **mesh,
                "name": f"{mesh.get('name', 'mesh')}_part_{part:03d}",
                "primitives": primitives[first:first + limit],
            }
            if first == 0:
                mesh_groups[index] = chunk
                chunks.append(index)
            else:
                chunks.append(len(mesh_groups))
                mesh_groups.append(chunk)
        split_groups[index] = chunks

    if not split_groups:
        return 0
    nodes = data["nodes"]
    for node_id, node in original_nodes:
        mesh_index = node.get("mesh")
        if mesh_index not in split_groups:
            continue
        for animation in data.get("animations", []):
            if any(channel["target"].get("node") == node_id and channel["target"]["path"] == "weights"
                   for channel in animation["channels"]):
                raise ValueError("A partitioned node has animated morph weights")
        node.pop("mesh")
        skin = node.pop("skin", None)
        weights = node.pop("weights", None)
        name = node.get("name", f"node_{node_id}")
        children = node.setdefault("children", [])
        for part, chunk in enumerate(split_groups[mesh_index]):
            child = {"name": f"{name}_part_{part:03d}", "mesh": chunk}
            if skin is not None:
                child["skin"] = skin
            if weights is not None:
                child["weights"] = weights
            children.append(len(nodes))
            nodes.append(child)
    return len(split_groups)


def glb_bytes(data, buffer):
    contents = json.dumps(data, ensure_ascii=False, allow_nan=False, separators=(",", ":")).encode("utf-8")
    contents += b" " * (-len(contents) % 4)
    payload = buffer + b"\0" * (-len(buffer) % 4)
    return (
        struct.pack("<4sII", b"glTF", 2, 28 + len(contents) + len(payload))
        + struct.pack("<I4s", len(contents), b"JSON")
        + contents
        + struct.pack("<I4s", len(payload), b"BIN\0")
        + payload
    )


def repartition_file(path):
    if path.suffix == ".gltf":
        data = json.loads(path.read_text(encoding="utf-8"))
        affected = partition_meshes(data)
        if not affected:
            return 0
        output = (json.dumps(data, ensure_ascii=False, allow_nan=False, separators=(",", ":")) + "\n").encode()
    elif path.suffix == ".glb":
        before = path.read_bytes()
        magic, version, size, json_size, json_tag = struct.unpack_from("<4sIII4s", before)
        if magic != b"glTF" or version != 2 or size != len(before) or json_tag != b"JSON":
            raise ValueError(f"Unexpected GLB header: {path}")
        data = json.loads(before[20:20 + json_size])
        affected = partition_meshes(data)
        if not affected:
            return 0
        bin_size, bin_tag = struct.unpack_from("<I4s", before, 20 + json_size)
        payload = before[28 + json_size:]
        if bin_tag != b"BIN\0" or len(payload) != bin_size:
            raise ValueError(f"Unexpected GLB buffer: {path}")
        output = glb_bytes(data, payload)
    else:
        raise ValueError(f"Unknown glTF extension: {path}")
    with NamedTemporaryFile(prefix=".partition-", dir=path.parent, delete=False) as handle:
        staging = Path(handle.name)
    try:
        staging.write_bytes(output)
        staging.chmod(path.stat().st_mode & 0o777)
        staging.replace(path)
    finally:
        staging.unlink(missing_ok=True)
    return affected


class Document:
    def __init__(self):
        self.data = {
            "asset": {"version": "2.0", "generator": "prototype offline interchange"},
            "scene": 0,
            "scenes": [{"nodes": []}],
            "nodes": [],
            "meshes": [],
            "bufferViews": [],
            "accessors": [],
        }
        self.buffer = bytearray()

    def append(self, key, item):
        group = self.data.setdefault(key, [])
        group.append(item)
        return len(group) - 1

    def view(self, payload, target=None):
        self.buffer.extend(b"\0" * (-len(self.buffer) % 4))
        view = {"buffer": 0, "byteOffset": len(self.buffer), "byteLength": len(payload)}
        if target is not None:
            view["target"] = target
        buffer_index = self.append("bufferViews", view)
        self.buffer.extend(payload)
        return buffer_index

    def accessor(self, rows, kind, component=5126, *, target=None, normalized=False, bounds=False):
        formats = {5121: "B", 5123: "H", 5125: "I", 5126: "f"}
        widths = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}
        width = widths[kind]
        if not rows:
            raise ValueError("glTF accessors cannot be empty")
        if width == 1:
            rows = [(value,) for value in rows]
        values = tuple(chain.from_iterable(rows))
        if len(values) != len(rows) * width:
            raise ValueError(f"glTF {kind} component count")
        if component == 5126 and not all(math.isfinite(v) for v in values):
            raise ValueError(f"glTF {kind} attribute contains non-finite values")
        payload = struct.pack(f"<{len(values)}{formats[component]}", *values)
        buffer_index = self.view(payload, target)
        item = {"bufferView": buffer_index, "componentType": component, "count": len(rows), "type": kind}
        if normalized:
            item["normalized"] = True
        if bounds:
            item["min"] = [min(axis) for axis in zip(*rows)]
            item["max"] = [max(axis) for axis in zip(*rows)]
        return self.append("accessors", item)

    def node(self, *, root=True, **data):
        index = self.append("nodes", data)
        if root:
            self.data["scenes"][0]["nodes"].append(index)
        return index

    def write(self, path):
        partition_meshes(self.data)
        self.data["buffers"] = [{"byteLength": len(self.buffer)}]
        if path.suffix.lower() == ".gltf":
            binary = path.with_suffix(".bin")
            self.data["buffers"][0]["uri"] = binary.name
            binary.write_bytes(self.buffer)
            write_json(path, self.data)
            return
        if path.suffix.lower() != ".glb":
            raise ValueError(f"Unsupported output name {path.name}")
        path.write_bytes(glb_bytes(self.data, self.buffer))
