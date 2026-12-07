class_name MatchState
extends RefCounted

const MAX_RESERVED_SEATS: int = 6

const PHASE_TURN_MAIN: String = "TURN_MAIN"
const PHASE_COMBAT_REACTION: String = "COMBAT_REACTION"
const PHASE_FINISHED: String = "FINISHED"

var match_id: String = ""
var rules_version: String = "0.1.0"
var pack_id: String = ""
var pack_version: String = ""
var rules_mode: String = "test_sandbox" # "test_sandbox" | "exact"
var version: int = 1
var rng_seed: int = 12345
var rng_state: int = 0
var scripted_rolls: Array[int] = []

var phase: String = PHASE_TURN_MAIN
var active_seat: int = 0
var seat_order: Array[int] = []
var players: Dictionary = {} # seat_idx (int) -> Dictionary

# Board grid: "x,y" -> Dictionary {coords, tile_instance_id, tile_id, side, rotation_deg, is_entrance, links}
var board_cells: Dictionary = {}
var unrevealed_tile_stack: Array[Dictionary] = []

# Persistent roaming monsters on board: token_id -> {token_id, card_id, instance_id, title, base_power, cell_key, is_boss}
var roaming_monsters: Dictionary = {}
var next_monster_seq: int = 1
var searched_this_turn: Dictionary = {} # cell_key -> true (reset on turn end)

# Currently drawn room tile awaiting orientation & placement by active player during exploration:
# Empty when closed, or {owner_seat, direction, dest_key, move_cost, tile_instance_id, tile_id, side}
var pending_exploration: Dictionary = {}

# Card instances map: instance_id -> {instance_id, card_id, copy_index, deck, zone, owner_seat}
var card_instances: Dictionary = {}
var tactic_draw_pile: Array[String] = []
var loot_draw_pile: Array[String] = []
var encounter_draw_pile: Array[String] = []
var discard_pile: Array[String] = []

# Active modifiers: Array of {modifier_id, source_instance_id, source_title, target_type, target_id, stat, delta, duration, room_key}
var active_modifiers: Array[Dictionary] = []
var next_modifier_seq: int = 1

# Active combat: null or Dictionary
var active_combat: Dictionary = {}

# Reaction window: null or Dictionary {window_id, window_type, pending_seats, passed_seats, trigger_actor}
var reaction_window: Dictionary = {}

# Processed command keys for idempotency: action_key -> cached response summary
var processed_action_keys: Dictionary = {}

# Event log entries: Array of {seq, visibility, owner_seat, public_text, owner_text}
var journal: Array[Dictionary] = []
var match_result: Dictionary = {} # {outcome, winners, reason}


func next_die_roll(rng: RandomNumberGenerator) -> int:
	if not scripted_rolls.is_empty():
		var val: int = scripted_rolls.pop_front()
		rng_state = int(rng.state)
		return clampi(val, 1, 6)
	var rolled := rng.randi_range(1, 6)
	rng_state = int(rng.state)
	return rolled


static func cell_key(coords: Vector2i) -> String:
	return "%d,%d" % [coords.x, coords.y]


static func parse_cell_key(key: String) -> Vector2i:
	var parts := key.split(",")
	if parts.size() != 2:
		return Vector2i.ZERO
	return Vector2i(int(parts[0]), int(parts[1]))


func export_host_save() -> Dictionary:
	return {
		"match_id": match_id,
		"rules_version": rules_version,
		"pack_id": pack_id,
		"pack_version": pack_version,
		"rules_mode": rules_mode,
		"version": version,
		"rng_seed": rng_seed,
		"rng_state": rng_state,
		"scripted_rolls": scripted_rolls.duplicate(),
		"phase": phase,
		"active_seat": active_seat,
		"seat_order": seat_order.duplicate(),
		"players": players.duplicate(true),
		"board_cells": board_cells.duplicate(true),
		"unrevealed_tile_stack": unrevealed_tile_stack.duplicate(true),
		"roaming_monsters": roaming_monsters.duplicate(true),
		"next_monster_seq": next_monster_seq,
		"searched_this_turn": searched_this_turn.duplicate(true),
		"pending_exploration": pending_exploration.duplicate(true),
		"card_instances": card_instances.duplicate(true),
		"tactic_draw_pile": tactic_draw_pile.duplicate(),
		"loot_draw_pile": loot_draw_pile.duplicate(),
		"encounter_draw_pile": encounter_draw_pile.duplicate(),
		"discard_pile": discard_pile.duplicate(),
		"active_modifiers": active_modifiers.duplicate(true),
		"next_modifier_seq": next_modifier_seq,
		"active_combat": active_combat.duplicate(true),
		"reaction_window": reaction_window.duplicate(true),
		"processed_action_keys": processed_action_keys.duplicate(true),
		"journal": journal.duplicate(true),
		"match_result": match_result.duplicate(true)
	}


static func from_host_save(data: Dictionary) -> MatchState:
	var st := MatchState.new()
	st.match_id = str(data.get("match_id", ""))
	st.rules_version = str(data.get("rules_version", "0.1.0"))
	st.pack_id = str(data.get("pack_id", ""))
	st.pack_version = str(data.get("pack_version", ""))
	st.rules_mode = str(data.get("rules_mode", "test_sandbox"))
	st.version = int(data.get("version", 1))
	st.rng_seed = int(data.get("rng_seed", 12345))
	st.rng_state = int(data.get("rng_state", 0))
	st.scripted_rolls.assign(data.get("scripted_rolls", []))
	st.phase = str(data.get("phase", PHASE_TURN_MAIN))
	st.active_seat = int(data.get("active_seat", 0))
	st.seat_order.assign(data.get("seat_order", []))

	st.players = {}
	var raw_players: Dictionary = data.get("players", {})
	for k in raw_players.keys():
		st.players[int(k)] = (raw_players[k] as Dictionary).duplicate(true)

	st.board_cells = (data.get("board_cells", {}) as Dictionary).duplicate(true)
	st.unrevealed_tile_stack.assign((data.get("unrevealed_tile_stack", []) as Array).duplicate(true))
	st.roaming_monsters = (data.get("roaming_monsters", {}) as Dictionary).duplicate(true)
	st.next_monster_seq = int(data.get("next_monster_seq", 1))
	st.searched_this_turn = (data.get("searched_this_turn", {}) as Dictionary).duplicate(true)
	st.pending_exploration = (data.get("pending_exploration", {}) as Dictionary).duplicate(true)
	st.card_instances = (data.get("card_instances", {}) as Dictionary).duplicate(true)
	st.tactic_draw_pile.assign(data.get("tactic_draw_pile", []))
	st.loot_draw_pile.assign(data.get("loot_draw_pile", []))
	st.encounter_draw_pile.assign(data.get("encounter_draw_pile", []))
	st.discard_pile.assign(data.get("discard_pile", []))
	st.active_modifiers.assign((data.get("active_modifiers", []) as Array).duplicate(true))
	st.next_modifier_seq = int(data.get("next_modifier_seq", 1))
	st.active_combat = (data.get("active_combat", {}) as Dictionary).duplicate(true)
	st.reaction_window = (data.get("reaction_window", {}) as Dictionary).duplicate(true)
	st.processed_action_keys = (data.get("processed_action_keys", {}) as Dictionary).duplicate(true)
	st.journal.assign((data.get("journal", []) as Array).duplicate(true))
	st.match_result = (data.get("match_result", {}) as Dictionary).duplicate(true)
	return st


func build_player_projection(viewer_seat: int, pack: ContentPack) -> Dictionary:
	var public_players: Array[Dictionary] = []
	for seat in seat_order:
		var p: Dictionary = players[seat]
		var equipped_public: Array[Dictionary] = []
		var equip_map: Dictionary = p.get("equipment", {})
		for slot_key in equip_map.keys():
			var inst_id := str(equip_map[slot_key])
			if not inst_id.is_empty() and card_instances.has(inst_id):
				var cid := str(card_instances[inst_id].get("card_id", ""))
				equipped_public.append({
					"slot": slot_key,
					"instance_id": inst_id,
					"card_id": cid,
					"title": str(pack.card_defs.get(cid, {}).get("title", cid))
				})
		public_players.append({
			"seat": seat,
			"name": p.get("name", "Игрок"),
			"color_id": p.get("color_id", "amber"),
			"marker": p.get("marker", "A"),
			"level": p.get("level", 1),
			"health": p.get("health", 4),
			"max_health": p.get("max_health", 4),
			"move_points": p.get("move_points", 3),
			"gold": p.get("gold", 0),
			"cell_key": p.get("cell_key", "0,0"),
			"is_alive": p.get("is_alive", true),
			"searched_here": searched_this_turn.has(str(p.get("cell_key", "0,0"))) and seat == active_seat,
			"hand_count": (p.get("hand", []) as Array).size(),
			"equipment": equipped_public
		})

	var my_hand: Array[Dictionary] = []
	if players.has(viewer_seat):
		for inst_id in players[viewer_seat].get("hand", []):
			var inst: Dictionary = card_instances.get(inst_id, {})
			var cid := str(inst.get("card_id", ""))
			var cdef: Dictionary = pack.card_defs.get(cid, {})
			my_hand.append({
				"instance_id": inst_id,
				"card_id": cid,
				"title": cdef.get("title", cid),
				"rules_text": cdef.get("rules_text", ""),
				"kind": cdef.get("kind", ""),
				"deck": cdef.get("deck", ""),
				"window": cdef.get("effect", {}).get("window", "")
			})

	var visible_journal: Array[String] = []
	for entry in journal:
		if int(entry.get("owner_seat", -1)) == viewer_seat and not str(entry.get("owner_text", "")).is_empty():
			visible_journal.append(str(entry.get("owner_text", "")))
		elif str(entry.get("visibility", "PUBLIC")) == "PUBLIC":
			visible_journal.append(str(entry.get("public_text", "")))

	var discard_public: Array[Dictionary] = []
	for inst_id in discard_pile:
		var cid := str(card_instances.get(inst_id, {}).get("card_id", ""))
		discard_public.append({
			"instance_id": inst_id,
			"card_id": cid,
			"title": str(pack.card_defs.get(cid, {}).get("title", cid))
		})

	var pending_exp_public: Dictionary = {}
	if not pending_exploration.is_empty():
		var ptid := str(pending_exploration.get("tile_id", ""))
		var pside := str(pending_exploration.get("side", "side_a"))
		var pside_def: Dictionary = pack.room_tile_defs.get(ptid, {}).get(pside, {})
		pending_exp_public = {
			"owner_seat": int(pending_exploration.get("owner_seat", -1)),
			"direction": str(pending_exploration.get("direction", "")),
			"dest_key": str(pending_exploration.get("dest_key", "")),
			"move_cost": int(pending_exploration.get("move_cost", 1)),
			"tile_id": ptid,
			"side": pside,
			"title": str(pside_def.get("title", ptid)),
			"rules_text": str(pside_def.get("rules_text", "")),
			"default_links": (pside_def.get("default_links", {}) as Dictionary).duplicate()
		}

	return {
		"match_id": match_id,
		"version": version,
		"viewer_seat": viewer_seat,
		"rules_mode": rules_mode,
		"pack_id": pack_id,
		"phase": phase,
		"active_seat": active_seat,
		"players": public_players,
		"my_hand": my_hand,
		"board_cells": board_cells.duplicate(true),
		"roaming_monsters": roaming_monsters.duplicate(true),
		"pending_exploration": pending_exp_public,
		"unrevealed_tiles_remaining": unrevealed_tile_stack.size(),
		"deck_counts": {
			"tactic": tactic_draw_pile.size(),
			"loot": loot_draw_pile.size(),
			"encounter": encounter_draw_pile.size(),
			"discard": discard_pile.size()
		},
		"discard_public": discard_public,
		"active_modifiers": active_modifiers.duplicate(true),
		"active_combat": active_combat.duplicate(true),
		"combat_breakdown": _compute_projection_combat_breakdown(pack),
		"reaction_window": reaction_window.duplicate(true),
		"journal": visible_journal,
		"match_result": match_result.duplicate(true)
	}


func _compute_projection_combat_breakdown(pack: ContentPack) -> Dictionary:
	if active_combat.is_empty():
		return {}
	var fighter_seat := int(active_combat.get("fighter_seat", -1))
	var fighter: Dictionary = players.get(fighter_seat, {})
	var room_key := str(active_combat.get("cell_key", "0,0"))
	var player_base := int(fighter.get("level", 1))
	var player_perm := 0
	var player_temp := 0
	var creature_base := int(active_combat.get("creature_base_power", 1))
	var creature_mods := 0

	for mod in active_modifiers:
		if str(mod.get("stat", "")) == "combat_power":
			var t_type := str(mod.get("target_type", ""))
			var t_id := str(mod.get("target_id", ""))
			var dur := str(mod.get("duration", ""))
			var delta := int(mod.get("delta", 0))
			if t_type == "seat" and int(t_id) == fighter_seat:
				if dur == "WHILE_EQUIPPED":
					player_perm += delta
				else:
					player_temp += delta
			elif t_type == "combat_side":
				if t_id == "player":
					player_temp += delta
				elif t_id == "creature":
					creature_mods += delta
		elif str(mod.get("stat", "")) == "creature_power" and str(mod.get("room_key", "")) == room_key:
			creature_mods += int(mod.get("delta", 0))

	var room_mod := 0
	var room_creature_mod := 0
	var room_cell: Dictionary = board_cells.get(room_key, {})
	if not room_cell.is_empty() and not bool(room_cell.get("is_entrance", false)):
		var tid := str(room_cell.get("tile_id", ""))
		var side_key := str(room_cell.get("side", "side_a"))
		var eff = pack.room_tile_defs.get(tid, {}).get(side_key, {}).get("effect", null)
		if typeof(eff) == TYPE_DICTIONARY:
			if str(eff.get("stat", "")) == "combat_power":
				room_mod = int(eff.get("delta", 0))
			elif str(eff.get("stat", "")) == "creature_power":
				room_creature_mod = int(eff.get("delta", 0))

	var player_total := player_base + player_perm + player_temp + room_mod
	var creature_total := maxi(1, creature_base + creature_mods + room_creature_mod)
	return {
		"fighter_seat": fighter_seat,
		"player_base": player_base,
		"player_permanent_mods": player_perm,
		"player_temp_mods": player_temp,
		"room_player_mod": room_mod,
		"player_total": player_total,
		"creature_title": str(active_combat.get("creature_title", "Существо")),
		"creature_base": creature_base,
		"creature_mods": creature_mods + room_creature_mod,
		"creature_total": creature_total,
		"player_winning": player_total > creature_total
	}
