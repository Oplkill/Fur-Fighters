#!/usr/bin/env python3
"""Convert the World Quack authored story models and telescope resources."""

import argparse
import hashlib
import json
from pathlib import Path
import sys

from export_combat import export_sprites
from export_level_memory import memory_property


ROOT = Path(__file__).resolve().parents[1]
GENERATED = ROOT / "generated"
SCENES = ROOT / "scenes"


def install(level: Path, resource: str, node: str) -> None:
    text = level.read_text(encoding="utf-8")
    if 'id="source_city_briefing"' in text:
        return
    index = text.index("[ext_resource ")
    level.write_text(text[:index] + resource + text[index:].rstrip() + "\n\n" + node + "\n", encoding="utf-8")


def export_gorilla_tether(game: Path, scene: dict, path: Path) -> None:
    from ffdeep import read_pgms
    from fftool import read_lpc, read_tdb
    from native_materials import decode_texture

    raw = (game / scene["source"]["path"]).read_bytes()
    if hashlib.sha256(raw).hexdigest() != scene["source"]["sha256"]:
        raise ValueError("World Quack tether source revision changed")
    ropes = [scene["placements"][index] for index in (667, 712)]
    if any(row["actor_type"] != 0x966A for row in ropes) or ropes[0]["parameters"][2] != ropes[1]["parameters"][2]:
        raise ValueError("World Quack inflatable tethers no longer share a texture")
    mesh = read_pgms(next(chunk for tag, _, chunk in read_lpc(raw) if tag == b"PGMS"))
    header, pixels = mesh.textures[ropes[0]["parameters"][2]]
    textures = read_tdb((game / "texdb.tdb").read_bytes()).textures
    name = header[4:36].split(b"\0")[0].lower()
    pixels = next((data for entry, data in textures if entry[4:36].split(b"\0")[0].lower() == name), pixels)
    decode_texture(header, pixels).save(path)


def bake(source: Path) -> None:
    sys.path[:0] = [str(source / "prototype"), str(source / "reversed-game/tools"),
                    str(ROOT / "tools/asset_pipeline")]
    from export_port_assets import TextureStore, load_readers
    from models import write_skeletons

    data = json.loads((GENERATED / "newyk_l1/scene.json").read_text(encoding="utf-8"))
    evidence = json.loads((source / "lab/world-quack-centre/scene/story-npcs.json").read_text(encoding="utf-8"))
    if data["source"]["sha256"] != evidence["sha256"]:
        raise ValueError("World Quack briefing source revision changed")
    actors = {row["index"]: row for row in evidence["records"]}
    paths = GENERATED / "world_quack_briefing"
    paths.mkdir(parents=True, exist_ok=True)
    game = source / "orig_game/Fur Fighters"
    tether = paths / "gorilla_tether.png"
    if not tether.exists():
        export_gorilla_tether(game, data, tether)
    if not (paths / "atlas_103.png").exists():
        export_sprites(game, paths, (0x67,))
    chain = json.loads((source / "lab/world-quack-centre/scene/quack-chains.json").read_text(encoding="utf-8"))
    if data["source"]["sha256"] != chain["sha256"]:
        raise ValueError("World Quack finale source revision changed")
    skeletons = {
        actors[443]["model"],
        actors[196]["model"],
        actors[114]["model"],
        actors[453]["model"],
        chain["gorilla_model"].removeprefix("Skeletons/"),
    }
    def asset_slug(name):
        return name.lower().removesuffix(".skl").replace("/", "-")

    missing = {
        name for name in skeletons
        if not (paths / asset_slug(name) / f"{asset_slug(name)}.glb").exists()
    }
    if missing:
        readers = load_readers(source)
        textures = readers[1].read_tdb((game / "texdb.tdb").read_bytes())
        output = write_skeletons(game, source, missing, {}, textures, readers,
                                 TextureStore, paths, texture_overrides={})
        if output["unresolved"]:
            raise ValueError("World Quack story skeleton cannot be loaded")
    manifest_path = paths / "manifest.json"
    converted = {}
    for name in sorted(skeletons):
        slug = asset_slug(name)
        relative = f"{slug}/{slug}"
        model = json.loads((paths / f"{relative}.json").read_text(encoding="utf-8"))
        converted[name] = {
            "path": f"{relative}.glb",
            "metadata": f"{relative}.json",
            "source_sha256": model["source_sha256"],
            "clips": len(model["clips"]),
        }
    manifest_path.write_text(json.dumps({
        "format": "prototype.skeletons.v1",
        "skeletons": converted,
        "actor_bindings": {},
        "unresolved": [],
    }, separators=(",", ":")) + "\n", encoding="utf-8")
    manifest = json.loads((GENERATED / "bosses/newyk_bs/manifest.json").read_text(encoding="utf-8"))
    offsets = {}
    for index in (196, 375, 443, 625):
        actual = actors[index]["constructor_matrix"][12:15]
        authored = data["placements"][index]["matrix"][12:15]
        offsets[index] = "Vector3(" + ", ".join(str(a - b) for a, b in zip(actual, authored)) + ")"
    memory = memory_property(data)
    scene = SCENES / "world_quack/briefing.tscn"
    scene.parent.mkdir(parents=True, exist_ok=True)
    if not scene.exists():
        with scene.open("x", encoding="utf-8") as output:
            output.write(f'''[gd_scene format=3]

[ext_resource type="Script" path="res://scripts/world_quack/briefing.gd" id="briefing"]
[ext_resource type="Script" path="res://scripts/undermill/lesson_actor.gd" id="general"]
[ext_resource type="Script" path="res://scripts/machinery/story_actor.gd" id="story"]
[ext_resource type="PackedScene" path="res://generated/bosses/newyk_bs/skeletons/npc-general/npc-general.glb" id="general_model"]
[ext_resource type="PackedScene" path="res://generated/world_quack_briefing/npc-bikini/npc-bikini.glb" id="birdie_model"]
[ext_resource type="Texture2D" path="res://generated/world_quack_briefing/atlas_103.png" id="mask"]

[ext_resource type="Script" path="res://scripts/world_quack/security_actor.gd" id="security"]
[ext_resource type="Script" path="res://scripts/world_quack/city_gorilla.gd" id="gorilla"]
[ext_resource type="PackedScene" path="res://generated/world_quack_briefing/npc-security/npc-security.glb" id="security_model"]
[ext_resource type="PackedScene" path="res://generated/world_quack_briefing/enemies-nybear/enemies-nybear.glb" id="lift_bear_model"]
[ext_resource type="PackedScene" path="res://generated/world_quack_briefing/npc-bear_npc/npc-bear_npc.glb" id="roof_bear_model"]
[ext_resource type="PackedScene" path="res://generated/world_quack_briefing/blow/blow.glb" id="gorilla_model"]
[ext_resource type="Texture2D" path="res://generated/world_quack_briefing/gorilla_tether.png" id="gorilla_tether"]

[node name="CityBriefing" type="Node3D"]
script = ExtResource("briefing")
{memory}
general_rates = Array[float]({json.dumps(manifest["general_rates"])})

[node name="General" type="Marker3D" parent="."]
script = ExtResource("general")
source_id = &"apos_0625"
source_index = 625
model_data_path = "res://generated/bosses/newyk_bs/skeletons/npc-general/npc-general.json"
construction_offset = {offsets[625]}

[node name="Model" parent="General" instance=ExtResource("general_model")]

[node name="Birdie" type="Marker3D" parent="."]
script = ExtResource("story")
placement_id = &"apos_0443"
model_data_path = "res://generated/world_quack_briefing/npc-bikini/npc-bikini.json"
construction_shift = {offsets[443]}

[node name="Model" parent="Birdie" instance=ExtResource("birdie_model")]

[node name="StreetGuard" type="Marker3D" parent="."]
script = ExtResource("security")
placement_id = &"apos_0196"
model_data_path = "res://generated/world_quack_briefing/npc-security/npc-security.json"
construction_shift = {offsets[196]}

[node name="Model" parent="StreetGuard" instance=ExtResource("security_model")]

[node name="UpperGuard" type="Marker3D" parent="."]
script = ExtResource("security")
placement_id = &"apos_0375"
model_data_path = "res://generated/world_quack_briefing/npc-security/npc-security.json"
construction_shift = {offsets[375]}

[node name="Model" parent="UpperGuard" instance=ExtResource("security_model")]

[node name="LiftBear" type="Marker3D" parent="."]
script = ExtResource("story")
placement_id = &"apos_0114"
model_data_path = "res://generated/world_quack_briefing/enemies-nybear/enemies-nybear.json"

[node name="Model" parent="LiftBear" instance=ExtResource("lift_bear_model")]

[node name="RoofBear" type="Marker3D" parent="."]
script = ExtResource("story")
placement_id = &"apos_0453"
model_data_path = "res://generated/world_quack_briefing/npc-bear_npc/npc-bear_npc.json"

[node name="Model" parent="RoofBear" instance=ExtResource("roof_bear_model")]

[node name="Inflatable" type="Marker3D" parent="."]
script = ExtResource("gorilla")
placement_id = &"apos_0407"
tether_id = &"apos_0667"
tether_texture = ExtResource("gorilla_tether")
model_data_path = "res://generated/world_quack_briefing/blow/blow.json"

[node name="Model" parent="Inflatable" instance=ExtResource("gorilla_model")]

[node name="RestoredInflatable" type="Marker3D" parent="."]
visible = false
script = ExtResource("gorilla")
placement_id = &"apos_0708"
tether_id = &"apos_0712"
tether_texture = ExtResource("gorilla_tether")
model_data_path = "res://generated/world_quack_briefing/blow/blow.json"

[node name="Model" parent="RestoredInflatable" instance=ExtResource("gorilla_model")]

[node name="Voice" type="AudioStreamPlayer" parent="."]
bus = &"Cinematic"

[node name="Telescope" type="CanvasLayer" parent="."]
layer = 7

[node name="Mask" type="TextureRect" parent="Telescope"]
visible = false
texture_filter = 1
anchor_right = 1.0
anchor_bottom = 1.0
mouse_filter = 2
expand_mode = 1
texture = ExtResource("mask")

[node name="Captions" type="CanvasLayer" parent="."]
layer = 8

[node name="Subtitle" type="Label" parent="Captions"]
visible = false
anchor_left = 0.08
anchor_top = 0.80
anchor_right = 0.92
anchor_bottom = 0.95
horizontal_alignment = 1
vertical_alignment = 1
autowrap_mode = 2
mouse_filter = 2
''')
    resource = '[ext_resource type="PackedScene" path="res://scenes/world_quack/briefing.tscn" id="source_city_briefing"]\n'
    node = '[node name="CityBriefing" parent="." instance=ExtResource("source_city_briefing")]'
    install(SCENES / "levels/newyk_l1.tscn", resource, node)
    print("World Quack authored story skeletons and telescope atlas slot 103")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source_project", type=Path)
    bake(parser.parse_args().source_project.resolve(strict=True))
