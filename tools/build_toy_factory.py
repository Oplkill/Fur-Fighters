#!/usr/bin/env python3
"""Rebuild only the original, data-only Toy Factory addon; no recovered map assets."""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1] / "addons/levels/toy_factory"
PARTS = []
PALETTE = {
    "concrete": "#b2b7ad", "asphalt": "#53656a", "mint": "#6eb8af",
    "dark": "#304d56", "yellow": "#efbc4e", "cream": "#e9e1c9",
    "red": "#c45e58", "blue": "#5894bd", "wood": "#b78b63",
    "green": "#83a467", "white": "#f4eddc", "ink": "#253e4a",
    "orange": "#db8950", "floor": "#b5bca9", "roof": "#78908c",
}


def part(kind, at, size=None, mat="concrete", collision=True, rotation=None, **extra):
    row = dict(kind=kind, at=at, material=mat)
    if size is not None:
        row["size"] = size
    if not collision:
        row["collision"] = False
    if rotation:
        row["rotation"] = rotation
    row.update(extra)
    PARTS.append(row)


def box(at, size, mat="concrete", **kw):
    part("box", at, size, mat, **kw)


def slab(x0, x1, z0, z1, y, mat="floor"):
    box([(x0+x1)/2, y-.2, (z0+z1)/2], [x1-x0, .4, z1-z0], mat)


def label(text, at, yaw=0, mat="ink"):
    part("label", at, mat=mat, rotation=[0, yaw, 0], text=text)


def stairs(at, width, rise, length, yaw=0):
    part("stairs", at, [width, rise, length], "yellow", rotation=[0, yaw, 0])


def wall_x(x, z0, z1, y, openings, mat="cream"):
    """Wall along Z with full-height doors, segmented windows on the remaining spans."""
    cursor = z0
    for low, high in sorted(openings) + [(z1, z1)]:
        if low > cursor:
            length = low-cursor
            box([x, y+1.05, (cursor+low)/2], [.65, 2.1, length], mat)
            box([x, y+5.9, (cursor+low)/2], [.65, 1.8, length], mat)
            for z in [cursor+.3, low-.3]:
                box([x, y+3.55, z], [.8, 2.9, .6], "dark")
        if high > low:
            box([x, y+5.9, (low+high)/2], [.7, 1.8, high-low], mat)
        cursor = high


def wall_z(z, x0, x1, y, openings, mat="cream"):
    cursor = x0
    for low, high in sorted(openings) + [(x1, x1)]:
        if low > cursor:
            box([(cursor+low)/2, y+1.05, z], [low-cursor, 2.1, .65], mat)
            box([(cursor+low)/2, y+5.9, z], [low-cursor, 1.8, .65], mat)
            for x in [cursor+.3, low-.3]:
                box([x, y+3.55, z], [.6, 2.9, .8], "dark")
        if high > low:
            box([(low+high)/2, y+5.9, z], [high-low, 1.8, .7], mat)
        cursor = high


def door_partition(z, x0, x1, y, doors, mat):
    cursor = x0
    for a, b in sorted(doors) + [(x1, x1)]:
        if a > cursor:
            box([(cursor+a)/2, y+3.2, z], [a-cursor, 6.4, .45], mat)
        if b > a:
            box([(a+b)/2, y+5.55, z], [b-a, 1.7, .45], mat)
        cursor = b


def table(x, y, z, mat="wood", w=7, d=3):
    box([x, y+1.55, z], [w, .4, d], mat)
    for dx in [-w*.38, w*.38]:
        for dz in [-d*.3, d*.3]:
            box([x+dx, y+.7, z+dz], [.45, 1.4, .45], "dark", collision=False)


def build():
    PARTS.clear()
    slab(-88, 88, -66, 66, -.12, "asphalt")
    # Yard perimeter, broad north/south flanking lanes and loading-door graphics.
    for x in [-88, 88]:
        box([x, 3, 0], [1, 6, 132], "dark")
    for z in [-66, 66]:
        box([0, 3, z], [176, 6, 1], "dark")
    slab(-7, 17, -48, 48, .04, "concrete")
    for z in range(-48, 49, 8):
        box([4, .075, z], [.5, .04, 4], "yellow", collision=False)
    for x in [-77, 78]:
        for z in [-47, 47]:
            box([x, 2, z], [9, 4, 6], "mint")
            box([x, 4.2, z], [9.4, .4, 6.4], "yellow")
    # Factory: large assembly hall, U-shaped mezzanine and a playable roof.
    slab(-70, -10, -30, 30, .1, "floor")
    slab(-70, -10, -30, 30, 14, "roof")
    slab(-66, -13, -27, -20, 7, "mint")
    slab(-66, -13, 20, 27, 7, "mint")
    slab(-66, -59, -20, 20, 7, "mint")
    for x in [-69.5, -10.5]:
        for z in [-29.5, -15, 15, 29.5]:
            box([x, 7, z], [1.4, 14, 1.4], "dark")
    for z in [-30, 30]:
        # North mezzanine doorway connects to the exterior half-height landing.
        openings = [(-48, -34)] if z < 0 else [(-47, -33)]
        wall_z(z, -70, -10, 0, openings, "mint")
        box([-40, 11, z], [60, 6, .7], "mint")
        if z < 0:
            # Keep the 7m door clear instead of sealing it with the upper wall.
            PARTS.pop()
            box([-60, 11, z], [20, 6, .7], "mint")
            box([-22, 11, z], [24, 6, .7], "mint")
    wall_x(-70, -30, 30, 0, [(-16, -8), (8, 16)], "mint")
    wall_x(-10, -30, 30, 0, [(-8, 8)], "mint")
    for z0, z1 in [(-30, -5), (5, 30)]:
        box([-10, 10.5, (z0+z1)/2], [.7, 7, z1-z0], "mint")
    box([-70, 10.5, 0], [.7, 7, 60], "mint")
    # Visible roof edge trim with openings at the stair arrival and skybridge.
    for z in [-30, 30]:
        box([-49 if z < 0 else -40, 14.6, z], [42 if z < 0 else 60, 1.2, .5], "yellow")
    for z0, z1 in [(-30, -5), (5, 30)]:
        box([-10, 14.6, (z0+z1)/2], [.5, 1.2, z1-z0], "yellow")
    box([-70, 14.6, 0], [.5, 1.2, 60], "yellow")
    # Two broad ramps with visible stair treads, a mezzanine entrance and roof access.
    stairs([-68, 0, -35], 7, 7, 23, 90)
    slab(-45, -36, -40, -26, 7, "mint")
    stairs([-36, 7, -35], 7, 7, 23, 90)
    slab(-13, -5, -40, -24, 14, "mint")
    slab(-22, -5, -28, -24, 14, "mint")
    # Factory roof to house floor 3; lower yard remains open beneath it.
    slab(-10, 20, -3.8, 3.8, 14, "yellow")
    for z in [-4, 4]:
        box([5, 14.65, z], [30, 1.3, .4], "dark")
    for x in [-4, 12]:
        for z in [-3.6, 3.6]:
            box([x, 7, z], [.8, 14, .8], "dark")
    label("TOY WORKS", [-9.55, 11, 0], 90, "yellow")
    label("ASSEMBLY", [-40, 5.3, -29.5], 0, "ink")
    label("ROOF / BRIDGE", [-42, 9.5, -29.4], 0, "ink")
    for x in [-59, -40, -21]:
        part("light", [x, 10.5, 0], mat="white", range=18, energy=1.2)
    # Assembly lines: rollers, worktables, original colourful toy blocks, cover.
    for z in [-11, 11]:
        table(-40, 0, z, "dark", 25, 4)
        for x in range(-50, -29, 3):
            part("cylinder", [x, 1.85, z], [.75, 4, .75], "yellow",
                 collision=False, rotation=[90, 0, 0])
        for x, material in [(-48, "red"), (-40, "blue"), (-32, "green")]:
            box([x, 3, z], [3, 2.2, 3], material)
    for x, z in [(-61, -8), (-58, 11), (-20, -19), (-20, 20)]:
        box([x, 2, z], [5, 4, 5], "wood")
        box([x, 4.15, z], [5.1, .3, 5.1], "yellow", collision=False)
    # Wind-up robot sculpture: completely original primitive artwork.
    for x in [-44, -38]:
        box([x, 15, 11], [3.8, 2, 6], "dark")
        box([x, 18, 11], [2.4, 4, 2.4], "yellow")
    box([-41, 22, 11], [9, 5, 5], "mint")
    box([-41, 27, 11], [7, 4.5, 5.5], "yellow")
    for z in [9.5, 12.5]:
        part("sphere", [-37.35, 27.3, z], [1.8, 1.8, 1.8], "white", collision=False)
        part("sphere", [-36.5, 27.3, z], [.8, .8, .8], "ink", collision=False)
    box([-36.95, 25.8, 11], [.2, .35, 2.8], "ink", collision=False)
    for x in [-47, -35]:
        box([x, 22, 11], [3, 2.2, 2.2], "orange")
    # Five residential floors, four rooms per floor plus a central corridor.
    themes = ["blue", "green", "orange", "mint", "red"]
    for floor in range(5):
        y = floor*7
        mat = themes[floor]
        slab(20, 54, -24, 24, y, "cream")
        slab(54, 68, -24, -15.5, y, "cream")
        slab(54, 68, -1, 24, y, "cream")
        if floor == 0:
            slab(54, 68, -15.5, -1, y, "cream")
        wall_x(20, -24, 24, y, [(-3.6, 3.6)], mat)
        wall_x(68, -24, 24, y, [], mat)
        wall_z(-24, 20, 68, y, [], mat)
        wall_z(24, 20, 68, y, [(21, 28), (60, 67)], mat)
        door_partition(-3.4, 20, 54, y, [(26, 32), (43, 49)], mat)
        door_partition(3.4, 20, 54, y, [(26, 32), (43, 49)], mat)
        # Rooms divided along X; corridor joins them and the stair hall.
        for z in [-14, 14]:
            box([36, y+3.2, z], [.45, 6.4, 20], mat)
        label(str(floor+1), [53.5, y+3.6, -20], 90, "yellow")
        label("BLOCK 5", [19.6, y+5.6, 0], -90, "yellow")
        for x in [29, 48]:
            box([x, y+6.25, 0], [3, .15, 1], "white", collision=False)
            part("light", [x, y+5.7, 0], mat="white", range=11, energy=1.0)
        # Furnishings keep a wide ring of passage around each room.
        table(27, y, -16, "wood", 6, 3)
        box([46, y+.65, -16], [6.8, 1.3, 9], mat)  # bed / padded seating
        box([46, y+1.35, -19], [6, .6, 2], "white", collision=False)
        box([28, y+1, 15], [6, 2, 4], "wood")
        box([28, y+2.6, 16], [6, 2.4, 1.2], mat)
        table(46, y, 15, mat, 6, 3)
        box([51.5, y+2.2, 22], [3.5, 4.4, 1.8], "wood")
        # Window trim/floor band gives every storey a recognisable colour.
        box([44, y-.05, 24.5], [48, .3, .6], mat, collision=False)
        if floor < 4:
            stairs([57, y, -16], 6, 3.5, 10)
            slab(54, 68, -6, -1, y+3.5, "mint")
            stairs([64, y+3.5, -6], 6, 3.5, 10, 180)
    # Roof with a fifth internal stair flight to a generous open lookout.
    slab(20, 54, -24, 24, 35, "roof")
    slab(54, 68, -24, -15.5, 35, "roof")
    slab(54, 68, -1, 24, 35, "roof")
    stairs([57, 28, -16], 6, 3.5, 10)
    slab(54, 68, -6, -1, 31.5, "mint")
    stairs([64, 31.5, -6], 6, 3.5, 10, 180)
    for x in [20, 68]:
        box([x, 35.6, 0], [.5, 1.2, 48], "yellow")
    for z in [-24, 24]:
        box([44 if z < 0 else 39, 35.6, z], [48 if z < 0 else 38, 1.2, .5], "yellow")
    box([44, 36.1, 10], [10, 2.2, 6], "dark")
    for x in [40, 44, 48]:
        part("cylinder", [x, 37.5, 10], [2.6, 1, 2.6], "mint")
    # Independent exterior escape route; alternate lanes prevent headroom overlap.
    for floor in range(5):
        y = floor*7
        if floor % 2 == 0:
            stairs([24, y, 32], 7, 7, 40, 90)
            slab(60, 72, 23, 47, y+7, "mint")
        else:
            stairs([64, y, 42], 7, 7, 40, -90)
            slab(18, 28, 23, 47, y+7, "mint")
    # Exterior route starts and rooftop arrival.
    slab(18, 28, 24, 36, 0, "concrete")
    slab(60, 72, 20, 47, 35, "mint")
    # Blue / red ground bases, safe cover, courtyard toys and flank directions.
    for x, mat in [(-58, "red"), (50, "blue")]:
        slab(x-5, x+5, -5, 5, .13, mat)
        box([x, .2, 0], [1, .12, 9], "yellow", collision=False)
    for x, z, mat in [(-2, -42, "red"), (10, 39, "blue"), (-77, 17, "green"), (78, -8, "yellow")]:
        box([x, 2, z], [6, 4, 6], mat)
        for dx in [-1.6, 1.6]:
            for dz in [-1.6, 1.6]:
                part("cylinder", [x+dx, 4.3, z+dz], [1.4, .6, 1.4], mat, collision=False)
    label("NORTH YARD", [5, 3, -51], 0, "yellow")
    label("SOUTH LOADING", [3, 3, 52], 180, "yellow")
    # Positions are clearance-aware spawn markers; floor heights are top surfaces.
    spawns = []
    for x, y, z, yaw in [
        (-58,0,-12,90),(-54,0,4,90),(-22,0,-23,-90),(-27,0,24,-90),
        (-77,0,-35,90),(-77,0,35,90),(4,0,-52,0),(4,0,53,180),
        (28,0,0,-90),(50,0,0,-90),(77,0,-34,-90),(77,0,34,-90),
        (-60,7,23,90),(-40,7,-24,0),(-24,14,12,90),
        (28,7,0,-90),(46,14,0,-90),(28,21,0,-90),(46,28,0,-90),(30,35,14,-90),
    ]:
        spawns.append(dict(at=[x,y+1,z], yaw=yaw))
    pickups = []
    for effect, x, y, z in [
        (6,-58,0,-15),(6,50,0,12),(8,-25,0,-20),(8,28,7,0),
        (12,5,14,0),(10,-62,7,20),(9,45,21,0),(17,45,28,-10),
        (18,44,35,0),(15,-40,14,21),
        (1,-60,0,20),(2,-28,0,19),(1,23,0,10),(2,49,7,-9),
        (1,28,14,8),(2,49,21,-9),(1,28,28,8),(2,-40,7,-24),
        (22,-26,0,22),(29,47,0,18),(31,-55,0,-20),(32,30,7,9),
        (28,47,28,9),(35,30,35,-12),(29,4,0,-43),(22,7,0,43),
    ]:
        pickups.append(dict(type=effect, at=[x,y+.75,z]))
    ROOT.mkdir(parents=True, exist_ok=True)
    manifest = dict(format="fur.level.v1", id="addon_toy_factory", title="Toy Factory · Block Five",
                    title_ru="Игрушечная фабрика · Пятый блок", author="Fur Fighters port",
                    version="1.0.0", players=[8,12], modes=["FREE","TEAM","INSTAGIB","PREDATOR","CTF","INFECTION","SURVIVAL"],
                    description="Assembly hall, roof skybridge, courtyard and a five-storey building with twenty rooms and two stair routes.")
    geometry = dict(format="fur.geometry.v1", palette=PALETTE, parts=PARTS)
    gameplay = dict(format="fur.gameplay.v1", spawns=spawns, pickups=pickups, kill_y=-24,
                    bases=[[-58,.15,0],[50,.15,0]])
    for filename, data in [("level.json",manifest),("geometry.json",geometry),("gameplay.json",gameplay)]:
        (ROOT/filename).write_text(json.dumps(data, ensure_ascii=False, indent=2)+"\n")
    print(f"{ROOT}: {len(PARTS)} geometry parts, {len(spawns)} starts, {len(pickups)} pickups.")


if __name__ == "__main__":
    build()
