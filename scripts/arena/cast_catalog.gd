extends RefCounted
## Allowlisted imported skeletons and the number of independent SourceGroup outfits.
## Peers only exchange the stable cast ID. Paths never come from the network.
const MODELS := {
	"beaver": ["final_l2_story/beaver/beaver.glb", 1],
	"chicken": ["dino_l1_story/chicken/chicken.glb", 1],
	"dinobaby": ["dino_l2_story/dinobaby/dinobaby.glb", 1],
	"dinoboy": ["dino_l1_story/dinoboy/dinoboy.glb", 1],
	"dinodad": ["dino_l2_story/dinodad/dinodad.glb", 1],
	"dinomum": ["dino_l1_story/dinomum/dinomum.glb", 1],
	"enemies-20thdfox": ["final_l3_story/enemies-20thdfox/enemies-20thdfox.glb", 1],
	"enemies-angkbear": ["combat/enemies/models/enemies-angkbear/enemies-angkbear.glb", 3],
	"enemies-angkcroc": ["combat/enemies/models/enemies-angkcroc/enemies-angkcroc.glb", 1],
	"enemies-angkdfox": ["combat/enemies/models/enemies-angkdfox/enemies-angkdfox.glb", 1],
	"enemies-angkpcock": ["combat/enemies/models/enemies-angkpcock/enemies-angkpcock.glb", 1],
	"enemies-armadillo": ["combat/enemies/models/enemies-armadillo/enemies-armadillo.glb", 1],
	"enemies-bambithump": ["final_l3_story/enemies-bambithump/enemies-bambithump.glb", 2],
	"enemies-bondbears": ["final_l3_story/enemies-bondbears/enemies-bondbears.glb", 3],
	"enemies-chameleon": ["combat/enemies/models/enemies-chameleon/enemies-chameleon.glb", 1],
	"enemies-croc": ["combat/enemies/models/enemies-croc/enemies-croc.glb", 1],
	"enemies-dambear": ["combat/enemies/models/enemies-dambear/enemies-dambear.glb", 3],
	"enemies-dfox": ["combat/enemies/models/enemies-dfox/enemies-dfox.glb", 1],
	"enemies-dinoarma": ["combat/enemies/models/enemies-dinoarma/enemies-dinoarma.glb", 1],
	"enemies-dinobear": ["combat/enemies/models/enemies-dinobear/enemies-dinobear.glb", 3],
	"enemies-dinocham": ["combat/enemies/models/enemies-dinocham/enemies-dinocham.glb", 1],
	"enemies-dinocroc": ["combat/enemies/models/enemies-dinocroc/enemies-dinocroc.glb", 1],
	"enemies-dinodfox": ["combat/enemies/models/enemies-dinodfox/enemies-dinodfox.glb", 1],
	"enemies-dinopcock": ["combat/enemies/models/enemies-dinopcock/enemies-dinopcock.glb", 1],
	"enemies-dpcock": ["combat/enemies/models/enemies-dpcock/enemies-dpcock.glb", 1],
	"enemies-fifi": ["final_l3_story/enemies-fifi/enemies-fifi.glb", 1],
	"enemies-finalcham": ["combat/enemies/models/enemies-finalcham/enemies-finalcham.glb", 1],
	"enemies-finalecroc": ["combat/enemies/models/enemies-finalecroc/enemies-finalecroc.glb", 1],
	"enemies-finbear": ["combat/enemies/models/enemies-finbear/enemies-finbear.glb", 3],
	"enemies-findfox": ["combat/enemies/models/enemies-findfox/enemies-findfox.glb", 1],
	"enemies-finpcock": ["combat/enemies/models/enemies-finpcock/enemies-finpcock.glb", 1],
	"enemies-gronda": ["combat/enemies/models/enemies-gronda/enemies-gronda.glb", 1],
	"enemies-hellarma": ["combat/enemies/models/enemies-hellarma/enemies-hellarma.glb", 1],
	"enemies-hellbear": ["combat/enemies/models/enemies-hellbear/enemies-hellbear.glb", 3],
	"enemies-hellcham": ["combat/enemies/models/enemies-hellcham/enemies-hellcham.glb", 1],
	"enemies-hellcroc": ["combat/enemies/models/enemies-hellcroc/enemies-hellcroc.glb", 1],
	"enemies-helldfox": ["bad_place_story/enemies-helldfox/enemies-helldfox.glb", 1],
	"enemies-islebear": ["combat/enemies/models/enemies-islebear/enemies-islebear.glb", 3],
	"enemies-islecham": ["combat/enemies/models/enemies-islecham/enemies-islecham.glb", 1],
	"enemies-isledfox": ["combat/enemies/models/enemies-isledfox/enemies-isledfox.glb", 1],
	"enemies-mrg_mra": ["final_l3_story/enemies-mrg_mra/enemies-mrg_mra.glb", 1],
	"enemies-nybear": ["combat/enemies/models/enemies-nybear/enemies-nybear.glb", 3],
	"enemies-nycroc": ["combat/enemies/models/enemies-nycroc/enemies-nycroc.glb", 1],
	"enemies-nypcock": ["combat/enemies/models/enemies-nypcock/enemies-nypcock.glb", 1],
	"enemies-shrimp": ["combat/enemies/models/enemies-shrimp/enemies-shrimp.glb", 1],
	"enemies-spacecroc": ["combat/enemies/models/enemies-spacecroc/enemies-spacecroc.glb", 1],
	"enemies-spbear": ["combat/enemies/models/enemies-spbear/enemies-spbear.glb", 3],
	"enemies-sppcock": ["combat/enemies/models/enemies-sppcock/enemies-sppcock.glb", 1],
	"fifi": ["final_l3_story/fifi/fifi.glb", 1],
	"npc-alien": ["story_npcs/npc-alien/npc-alien.glb", 1],
	"npc-bad_beaver": ["bad_place_story/npc-bad_beaver/npc-bad_beaver.glb", 1],
	"npc-bear_npc": ["jungle_story/npc-bear_npc/npc-bear_npc.glb", 2],
	"npc-bear_on_rack": ["bad_place_story/npc-bear_on_rack/npc-bear_on_rack.glb", 1],
	"npc-beaver": ["compound_story/npc-beaver/npc-beaver.glb", 5],
	"npc-beetleold": ["jungle_story/npc-beetleold/npc-beetleold.glb", 1],
	"npc-beetleyn": ["jungle_story/npc-beetleyn/npc-beetleyn.glb", 1],
	"npc-bikini": ["world_quack_briefing/npc-bikini/npc-bikini.glb", 2],
	"npc-claude": ["story_npcs/npc-claude/npc-claude.glb", 1],
	"npc-clude_rec": ["story_npcs/npc-clude_rec/npc-clude_rec.glb", 1],
	"npc-elle": ["jungle_story/npc-elle/npc-elle.glb", 1],
	"npc-flying_bear": ["final_l1_story/npc-flying_bear/npc-flying_bear.glb", 1],
	"npc-general": ["bosses/final_bs/skeletons/npc-general/npc-general.glb", 1],
	"npc-mai_sleep": ["bosses/angkr_bs/skeletons/npc-mai_sleep/npc-mai_sleep.glb", 1],
	"npc-meercatnpc": ["story_npcs/npc-meercatnpc/npc-meercatnpc.glb", 2],
	"npc-mouse": ["story_npcs/npc-mouse/npc-mouse.glb", 1],
	"npc-mrs_bung_rec": ["bosses/dino_bs/skeletons/npc-mrs_bung_rec/npc-mrs_bung_rec.glb", 1],
	"npc-mrs_reco_rec": ["bosses/dam_bs/skeletons/npc-mrs_reco_rec/npc-mrs_reco_rec.glb", 1],
	"npc-mrs_tweak_rec": ["bosses/newyk_bs/skeletons/npc-mrs_tweak_rec/npc-mrs_tweak_rec.glb", 1],
	"npc-sarge_rack": ["final_l3_story/npc-sarge_rack/npc-sarge_rack.glb", 1],
	"npc-security": ["world_quack_briefing/npc-security/npc-security.glb", 2],
	"npc-spacedk_jan": ["story_npcs/npc-spacedk_jan/npc-spacedk_jan.glb", 1],
	"npc-spaceduck": ["story_npcs/npc-spaceduck/npc-spaceduck.glb", 4],
	"npc-streetpunk": ["story_npcs/npc-streetpunk/npc-streetpunk.glb", 1],
	"npc-vignpcbp": ["bosses/final_bs/skeletons/npc-vignpcbp/npc-vignpcbp.glb", 1],
	"npc-vignpcmuta": ["bosses/final_bs/skeletons/npc-vignpcmuta/npc-vignpcmuta.glb", 1],
	"npc-vignpcnobp": ["bosses/final_bs/skeletons/npc-vignpcnobp/npc-vignpcnobp.glb", 1],
	"npc-winnie_sleep": ["bosses/angkr_bs/skeletons/npc-winnie_sleep/npc-winnie_sleep.glb", 1],
	"npc-winnie_with_pup": ["skeletons/npc-winnie_with_pup/npc-winnie_with_pup.glb", 1],
	"sarge": ["sarge/sarge/sarge.glb", 1],
	"viggonpc": ["final_l2_story/viggonpc/viggonpc.glb", 1],
}


## Construct the lightweight list once. Loading a rig is deferred until preview or spawn.
static func choices() -> Array:
	var items := []
	for key: String in MODELS:
		var path := "res://generated/" + String(MODELS[key][0])
		if not ResourceLoader.exists(path, "PackedScene"):
			continue
		var groups := int(MODELS[key][1])
		for group in groups:
			var suffix := "/%d" % group if group > 0 else ""
			items.append({"id": StringName("cast:" + key + suffix), "kind": "cast",
				"title": StringName("PORT_CAST_" + key.to_upper().replace("-", "_")),
				# The island beaver file only contains SourceGroup01.
				"group": 1 if key == "beaver" else group, "count": groups, "key": key, "path": path,
				"category": 1 if key.begins_with("enemies-") else 2})
	return items


## Resolve display names in the local language, including alternate mesh groups.
static func title(entry: Dictionary) -> String:
	var label := TranslationServer.translate(entry.title)
	if int(entry.get("count", 1)) == 1:
		return label
	if String(entry.key).ends_with("bear") and entry.count == 3:
		return "%s · %s" % [label, TranslationServer.translate(
			[&"PORT_CAST_POLAR", &"PORT_CAST_BLUE", &"PORT_CAST_BROWN"][entry.group])]
	return "%s · %d" % [label, entry.group + 1]


## Keep all split mesh parts of exactly one costume.
static func show_group(model: Node3D, index: int) -> void:
	var selected := "SourceGroup%02d" % index
	for part: Node3D in model.find_children("SourceGroup*", "Node3D", true, false):
		part.visible = String(part.name).get_slice("_", 0) == selected
