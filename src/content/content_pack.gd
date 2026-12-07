class_name ContentPack
extends RefCounted

const ALLOWED_WINDOWS: Array[String] = [
	"TURN_MAIN",
	"COMBAT_REACTION",
	"EQUIP_MAIN",
	"ENCOUNTER_SPAWN",
	"BOSS_ENCOUNTER",
	"WHILE_IN_ROOM",
	"STATIC"
]

const ALLOWED_DURATIONS: Array[String] = [
	"INSTANT",
	"UNTIL_END_OF_COMBAT",
	"UNTIL_END_OF_TURN",
	"WHILE_EQUIPPED",
	"UNTIL_LEAVE_ROOM",
	"UNTIL_DEFEATED"
]

const ALLOWED_OPS: Array[String] = [
	"INSPECT_AVAILABLE_EXITS",
	"ADD_MODIFIER",
	"SPAWN_CREATURE_TOKEN"
]

var manifest: Dictionary = {}
var card_defs: Dictionary = {}
var room_tile_defs: Dictionary = {}
var entrance_def: Dictionary = {}
var link_defs: Dictionary = {}
var search_table: Dictionary = {}
var compliance_entries: Array = []


static func load_from_manifest(manifest_path: String) -> Dictionary:
	var pack := ContentPack.new()
	var errors: Array[String] = []

	var manifest_res := _read_json(manifest_path)
	if not manifest_res.ok:
		return {"ok": false, "pack": null, "errors": [manifest_res.error]}

	pack.manifest = manifest_res.data
	_validate_manifest(pack.manifest, errors)
	if not errors.is_empty():
		return {"ok": false, "pack": null, "errors": errors}

	var cards_res := _read_json(str(pack.manifest.get("cards_file", "")))
	var rooms_res := _read_json(str(pack.manifest.get("rooms_file", "")))
	var links_res := _read_json(str(pack.manifest.get("links_file", "")))
	var reg_res := _read_json(str(pack.manifest.get("registry_file", "")))
	var search_path := str(pack.manifest.get("search_table_file", ""))

	for res in [cards_res, rooms_res, links_res, reg_res]:
		if not res.ok:
			errors.append(res.error)
	if not search_path.is_empty():
		var s_res := _read_json(search_path)
		if not s_res.ok:
			errors.append(s_res.error)
		else:
			pack.search_table = s_res.data
			_validate_search_table(pack.search_table, errors)
	if not errors.is_empty():
		return {"ok": false, "pack": null, "errors": errors}

	for link_item in links_res.data.get("links", []):
		var link_id := str(link_item.get("link_id", ""))
		if link_id.is_empty() or pack.link_defs.has(link_id):
			errors.append("Duplicate or empty link_id: %s" % link_id)
		else:
			pack.link_defs[link_id] = link_item

	for card_item in cards_res.data.get("cards", []):
		var cid := str(card_item.get("card_id", ""))
		if cid.is_empty() or pack.card_defs.has(cid):
			errors.append("Duplicate or empty card_id: %s" % cid)
			continue
		_validate_card(card_item, pack.manifest, errors)
		pack.card_defs[cid] = card_item

	pack.entrance_def = rooms_res.data.get("entrance", {})
	if pack.entrance_def.is_empty() or not bool(pack.entrance_def.get("immovable", false)):
		errors.append("Entrance definition missing or not marked immovable")

	for tile_item in rooms_res.data.get("room_tiles", []):
		var tid := str(tile_item.get("tile_id", ""))
		if tid.is_empty() or pack.room_tile_defs.has(tid):
			errors.append("Duplicate or empty tile_id: %s" % tid)
			continue
		_validate_room_tile(tile_item, pack.link_defs, errors)
		pack.room_tile_defs[tid] = tile_item

	pack.compliance_entries = reg_res.data.get("entries", [])
	_validate_compliance_registry(pack, reg_res.data, errors)

	return {
		"ok": errors.is_empty(),
		"pack": pack if errors.is_empty() else null,
		"errors": errors
	}


func can_run_mode(rules_mode: String) -> Dictionary:
	if rules_mode == "exact":
		if str(manifest.get("catalog_status", "")) != "verified_licensed":
			return {
				"ok": false,
				"reason": "Тестовый набор (%s) нельзя запускать в режиме «Точные правила» без полного проверенного реестра и подтверждённых прав." % str(manifest.get("pack_id", ""))
			}
		if not bool(manifest.get("allows_exact_rules_mode", false)):
			return {
				"ok": false,
				"reason": "Набор не разрешает запуск в режиме «Точные правила»."
			}
	return {"ok": true, "reason": ""}


func instantiate_card_copies() -> Array[Dictionary]:
	var instances: Array[Dictionary] = []
	var serial := 1
	var card_ids := card_defs.keys()
	card_ids.sort()
	for cid in card_ids:
		var def: Dictionary = card_defs[cid]
		var copies := int(def.get("copies", 1))
		for copy_idx in range(1, copies + 1):
			instances.append({
				"instance_id": "ci_%04d_%s_%d" % [serial, cid, copy_idx],
				"card_id": cid,
				"copy_index": copy_idx,
				"deck": str(def.get("deck", "tactic"))
			})
			serial += 1
	return instances


func instantiate_room_tile_copies() -> Array[Dictionary]:
	var instances: Array[Dictionary] = []
	var serial := 1
	var tile_ids := room_tile_defs.keys()
	tile_ids.sort()
	for tid in tile_ids:
		var def: Dictionary = room_tile_defs[tid]
		var copies := int(def.get("copies", 1))
		for copy_idx in range(1, copies + 1):
			instances.append({
				"tile_instance_id": "ti_%03d_%s_%d" % [serial, tid, copy_idx],
				"tile_id": tid,
				"copy_index": copy_idx,
				"active_side": "side_a"
			})
			serial += 1
	return instances


func resolve_search_roll(modified_roll: int) -> Dictionary:
	for rng_entry in search_table.get("ranges", []):
		var mn := int(rng_entry.get("min_roll", -99))
		var mx := int(rng_entry.get("max_roll", 99))
		if modified_roll >= mn and modified_roll <= mx:
			return rng_entry
	return {}


static func _validate_search_table(st: Dictionary, errors: Array[String]) -> void:
	var ranges: Array = st.get("ranges", [])
	if ranges.is_empty():
		errors.append("Search table must define non-empty ranges array")
		return
	for test_roll in range(1, 7):
		var matched := 0
		for r in ranges:
			if test_roll >= int(r.get("min_roll", 0)) and test_roll <= int(r.get("max_roll", 0)):
				matched += 1
		if matched != 1:
			errors.append("Search table roll %d matched %d ranges (expected 1)" % [test_roll, matched])


static func _read_json(path: String) -> Dictionary:
	if path.is_empty() or not FileAccess.file_exists(path):
		return {"ok": false, "data": {}, "error": "JSON file not found: %s" % path}
	var text := FileAccess.get_file_as_string(path)
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {"ok": false, "data": {}, "error": "Invalid JSON object in: %s" % path}
	return {"ok": true, "data": parsed, "error": ""}


static func _validate_manifest(m: Dictionary, errors: Array[String]) -> void:
	for req in ["pack_id", "schema_version", "pack_version", "catalog_status", "cards_file", "rooms_file", "links_file", "registry_file"]:
		if not m.has(req):
			errors.append("Manifest missing required key: %s" % req)
	if int(m.get("reserved_seats_capacity", 0)) < 6:
		errors.append("Manifest must reserve up to 6 seat identifiers for future expansion compatibility (§7 Addendum)")
	if str(m.get("catalog_status", "")) == "test" and bool(m.get("allows_exact_rules_mode", false)):
		errors.append("Test catalog cannot set allows_exact_rules_mode = true")


static func _validate_card(card: Dictionary, m: Dictionary, errors: Array[String]) -> void:
	var cid := str(card.get("card_id", "unknown"))
	if int(card.get("copies", 0)) < 1:
		errors.append("Card %s must have copies >= 1" % cid)
	var src: Dictionary = card.get("source", {})
	if bool(m.get("is_fictional_test_content", false)) and not bool(src.get("is_fictional", false)):
		errors.append("Card %s in fictional test pack must have source.is_fictional = true" % cid)
	var eff: Dictionary = card.get("effect", {})
	if eff.is_empty():
		errors.append("Card %s missing effect block" % cid)
		return
	var win := str(eff.get("window", ""))
	if not ALLOWED_WINDOWS.has(win):
		errors.append("Card %s has unsupported window: %s" % [cid, win])
	var dur := str(eff.get("duration", ""))
	if not ALLOWED_DURATIONS.has(dur):
		errors.append("Card %s has unsupported duration: %s" % [cid, dur])
	var ops: Array = eff.get("operations", [])
	if ops.is_empty():
		errors.append("Card %s must declare at least one operation" % cid)
	for op_item in ops:
		var op_name := str(op_item.get("op", ""))
		if not ALLOWED_OPS.has(op_name):
			errors.append("Card %s uses unknown operation: %s" % [cid, op_name])
	var vis: Dictionary = eff.get("visibility", {})
	if not vis.has("owner_log") or not vis.has("observer_log"):
		errors.append("Card %s visibility must define separate owner_log and observer_log" % cid)


static func _validate_room_tile(tile: Dictionary, links: Dictionary, errors: Array[String]) -> void:
	var tid := str(tile.get("tile_id", "unknown"))
	for side_key in ["side_a", "side_b"]:
		if not tile.has(side_key):
			errors.append("Room tile %s must define both sides (missing %s)" % [tid, side_key])
			continue
		var side: Dictionary = tile[side_key]
		var def_links: Dictionary = side.get("default_links", {})
		for dir in ["N", "E", "S", "W"]:
			var lid := str(def_links.get(dir, ""))
			if not links.has(lid):
				errors.append("Room tile %s (%s) direction %s references unknown link: %s" % [tid, side_key, dir, lid])


static func _validate_compliance_registry(pack: ContentPack, reg: Dictionary, errors: Array[String]) -> void:
	if str(reg.get("catalog_status", "")) != str(pack.manifest.get("catalog_status", "")):
		errors.append("Compliance registry catalog_status mismatch with manifest")
	var covered: Dictionary = {}
	for entry in pack.compliance_entries:
		covered[str(entry.get("definition_id", ""))] = entry
	for cid in pack.card_defs.keys():
		if not covered.has(cid):
			errors.append("Card %s missing from compliance_registry.json" % cid)
	for tid in pack.room_tile_defs.keys():
		if not covered.has(tid):
			errors.append("Room tile %s missing from compliance_registry.json" % tid)
	var ent_id := str(pack.entrance_def.get("tile_id", ""))
	if not covered.has(ent_id):
		errors.append("Entrance %s missing from compliance_registry.json" % ent_id)
