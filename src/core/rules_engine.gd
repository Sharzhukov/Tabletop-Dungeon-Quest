class_name RulesEngine
extends RefCounted

const DIR_OFFSETS: Dictionary = {
	"N": Vector2i(0, -1),
	"E": Vector2i(1, 0),
	"S": Vector2i(0, 1),
	"W": Vector2i(-1, 0)
}

const OPPOSITE_DIR: Dictionary = {
	"N": "S",
	"E": "W",
	"S": "N",
	"W": "E"
}

const DIR_ORDER: Array[String] = ["N", "E", "S", "W"]

var pack: ContentPack
var state: MatchState
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _init(content_pack: ContentPack = null, existing_state: MatchState = null) -> void:
	pack = content_pack
	if existing_state != null:
		state = existing_state
		_rng.seed = state.rng_seed
		if state.rng_state != 0:
			_rng.state = state.rng_state


static func create_match(content_pack: ContentPack, config: Dictionary) -> Dictionary:
	var rules_mode := str(config.get("rules_mode", "test_sandbox"))
	var mode_check := content_pack.can_run_mode(rules_mode)
	if not mode_check.ok:
		return {"ok": false, "engine": null, "error": mode_check.reason}

	var raw_seats: Array = config.get("seats", [])
	var min_seats := int(content_pack.manifest.get("supported_seats_min", 2))
	var max_seats := int(content_pack.manifest.get("supported_seats_max", 4))
	if raw_seats.size() < min_seats or raw_seats.size() > max_seats:
		return {
			"ok": false,
			"engine": null,
			"error": "Недопустимое число участников (%d). Набор поддерживает от %d до %d мест." % [raw_seats.size(), min_seats, max_seats]
		}

	var st := MatchState.new()
	st.match_id = str(config.get("match_id", "match_%d" % Time.get_unix_time_from_system()))
	st.pack_id = str(content_pack.manifest.get("pack_id", ""))
	st.pack_version = str(content_pack.manifest.get("pack_version", ""))
	st.rules_mode = rules_mode
	st.rng_seed = int(config.get("seed", 424242))
	st.scripted_rolls.assign(config.get("scripted_rolls", []))

	var engine := RulesEngine.new(content_pack, st)
	engine._rng.seed = st.rng_seed
	st.rng_state = int(engine._rng.state)

	# Place immovable Entrance at (0,0)
	var ent := content_pack.entrance_def
	st.board_cells["0,0"] = {
		"cell_key": "0,0",
		"coords": {"x": 0, "y": 0},
		"tile_instance_id": "ti_entrance_0",
		"tile_id": str(ent.get("tile_id", "tile_entrance_hall")),
		"title": str(ent.get("title", "Вход")),
		"side": "entrance",
		"rotation_deg": 0,
		"is_entrance": true,
		"immovable": true,
		"unflippable": true,
		"links": (ent.get("exits", {}) as Dictionary).duplicate()
	}

	# Instantiate room stack
	st.unrevealed_tile_stack = content_pack.instantiate_room_tile_copies()
	if bool(config.get("shuffle_decks", true)):
		engine._shuffle_array(st.unrevealed_tile_stack)

	# Instantiate card decks
	for inst in content_pack.instantiate_card_copies():
		var iid := str(inst.instance_id)
		var deck := str(inst.deck)
		var record := inst.duplicate()
		record["zone"] = "draw_" + deck
		record["owner_seat"] = -1
		st.card_instances[iid] = record
		match deck:
			"tactic":
				st.tactic_draw_pile.append(iid)
			"loot":
				st.loot_draw_pile.append(iid)
			"encounter":
				st.encounter_draw_pile.append(iid)

	if bool(config.get("shuffle_decks", true)):
		engine._shuffle_strings(st.tactic_draw_pile)
		engine._shuffle_strings(st.loot_draw_pile)
		engine._shuffle_strings(st.encounter_draw_pile)

	# Setup seats (supports reserved IDs 0..5)
	for s_info in raw_seats:
		var seat_idx := int(s_info.get("seat", st.seat_order.size()))
		if seat_idx < 0 or seat_idx >= MatchState.MAX_RESERVED_SEATS or st.players.has(seat_idx):
			return {"ok": false, "engine": null, "error": "Некорректный или дублирующийся индекс места: %d" % seat_idx}
		st.seat_order.append(seat_idx)
		st.players[seat_idx] = {
			"seat": seat_idx,
			"name": str(s_info.get("name", "Игрок %d" % (seat_idx + 1))),
			"color_id": str(s_info.get("color_id", "amber")),
			"marker": str(s_info.get("marker", char(65 + seat_idx))),
			"level": 1,
			"health": 4,
			"max_health": 4,
			"move_points": 3,
			"gold": 0,
			"cell_key": "0,0",
			"is_alive": true,
			"hand": [],
			"equipment": {}
		}

	st.active_seat = st.seat_order[0]

	# Deal initial closed hands (2 tactic + 1 loot in test pack if available)
	var deal_initial := bool(config.get("deal_initial_hands", true))
	if deal_initial:
		for seat in st.seat_order:
			engine._draw_card_to_hand(seat, "tactic")
			engine._draw_card_to_hand(seat, "tactic")
			engine._draw_card_to_hand(seat, "loot")

	engine._append_journal(-1, "PUBLIC", "Партия началась. Все фишки стоят у Входа (0, 0).", "")
	st.rng_state = int(engine._rng.state)
	return {"ok": true, "engine": engine, "error": ""}


func submit_action(command: Dictionary) -> Dictionary:
	var actor_seat := int(command.get("actor_seat", -1))
	var action_key := str(command.get("action_key", ""))
	var expected_version := int(command.get("expected_version", -1))
	var action_type := str(command.get("type", ""))
	var params: Dictionary = command.get("params", {})

	if action_key.is_empty():
		return _reject("ERROR_MISSING_ACTION_KEY", "Команда должна содержать уникальный action_key.")

	# Idempotency check BEFORE version check: repeated network packet returns cached outcome without double-applying
	if state.processed_action_keys.has(action_key):
		var cached: Dictionary = state.processed_action_keys[action_key].duplicate(true)
		cached["deduplicated"] = true
		return cached

	if not state.players.has(actor_seat):
		return _reject("ERROR_UNKNOWN_SEAT", "Участник с местом %d не зарегистрирован за столом." % actor_seat)

	if state.phase == MatchState.PHASE_FINISHED:
		return _reject("ERROR_MATCH_FINISHED", "Партия уже завершена.")

	# Local UI preview cancellation never mutates match version, spends resources, or rolls back revealed info
	if action_type == "CANCEL_PREVIEW":
		var noop_res := {
			"ok": true,
			"deduplicated": false,
			"preview_cancelled": true,
			"version": state.version,
			"reason": "Предпросмотр отменён локально без изменения состояния стола."
		}
		state.processed_action_keys[action_key] = noop_res.duplicate(true)
		return noop_res

	if expected_version != state.version:
		return _reject(
			"ERROR_VERSION_MISMATCH",
			"Версия состояния устарела (ожидалась %d, актуальная %d)." % [expected_version, state.version]
		)

	var actor: Dictionary = state.players[actor_seat]
	if not bool(actor.get("is_alive", true)):
		return _reject("ERROR_ACTOR_DEAD", "Погибший персонаж не может выполнять обычные действия.")

	var exec_result: Dictionary
	match action_type:
		"INSPECT_HAND_CARD":
			exec_result = _handle_inspect_hand_card(actor_seat, params)
		"EQUIP_CARD":
			exec_result = _handle_equip_card(actor_seat, params)
		"UNEQUIP_SLOT":
			exec_result = _handle_unequip_slot(actor_seat, params)
		"EXPLORE_AND_MOVE":
			exec_result = _handle_explore_and_move(actor_seat, params)
		"BEGIN_EXPLORATION":
			exec_result = _handle_begin_exploration(actor_seat, params)
		"COMMIT_EXPLORATION":
			exec_result = _handle_commit_exploration(actor_seat, params)
		"MOVE_STEP":
			exec_result = _handle_move_step(actor_seat, params)
		"SEARCH_ROOM":
			exec_result = _handle_search_room(actor_seat)
		"SELL_ITEMS_FOR_LEVEL":
			exec_result = _handle_sell_items_for_level(actor_seat, params)
		"CHALLENGE_BOSS":
			exec_result = _handle_challenge_boss(actor_seat)
		"MANIPULATE_TILE":
			exec_result = _handle_manipulate_tile(actor_seat, params)
		"START_TEST_COMBAT":
			exec_result = _handle_start_combat(actor_seat, params)
		"PLAY_CARD":
			exec_result = _handle_play_card(actor_seat, params)
		"PASS_REACTION":
			exec_result = _handle_pass_reaction(actor_seat)
		"END_TURN":
			exec_result = _handle_end_turn(actor_seat)
		_:
			return _reject("ERROR_UNKNOWN_ACTION", "Неизвестный тип команды: %s" % action_type)

	if not bool(exec_result.get("ok", false)):
		return exec_result

	if bool(exec_result.get("mutated", true)):
		state.version += 1
	state.rng_state = int(_rng.state)

	var response := {
		"ok": true,
		"deduplicated": false,
		"version": state.version,
		"summary": str(exec_result.get("summary", "Действие выполнено.")),
		"details": exec_result.get("details", {})
	}
	state.processed_action_keys[action_key] = response.duplicate(true)
	return response


func compute_combat_breakdown() -> Dictionary:
	if state.active_combat.is_empty():
		return {}
	var fighter_seat := int(state.active_combat.get("fighter_seat", -1))
	var fighter: Dictionary = state.players.get(fighter_seat, {})
	var room_key := str(state.active_combat.get("cell_key", "0,0"))

	var player_base := int(fighter.get("level", 1))
	var player_perm := 0
	var player_temp := 0
	var creature_base := int(state.active_combat.get("creature_base_power", 1))
	var creature_mods := 0

	for mod in state.active_modifiers:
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

	# Room passive combat modifier
	var room_cell: Dictionary = state.board_cells.get(room_key, {})
	var room_mod := _get_room_stat_modifier(room_cell, "combat_power")
	var room_creature_mod := _get_room_stat_modifier(room_cell, "creature_power")

	var player_total := player_base + player_perm + player_temp + room_mod
	var creature_total := maxi(1, creature_base + creature_mods + room_creature_mod)

	return {
		"fighter_seat": fighter_seat,
		"player_base": player_base,
		"player_permanent_mods": player_perm,
		"player_temp_mods": player_temp,
		"room_player_mod": room_mod,
		"player_total": player_total,
		"creature_title": str(state.active_combat.get("creature_title", "Существо")),
		"creature_base": creature_base,
		"creature_mods": creature_mods + room_creature_mod,
		"creature_total": creature_total,
		"player_winning": player_total > creature_total
	}


func _handle_inspect_hand_card(actor_seat: int, params: Dictionary) -> Dictionary:
	var inst_id := str(params.get("instance_id", ""))
	var hand: Array = state.players[actor_seat].get("hand", [])
	if not hand.has(inst_id):
		return _reject("ERROR_CARD_NOT_IN_HAND", "Карта не находится в вашей руке.")
	# Viewing/flipping card locally does NOT broadcast to public journal or mutate public state
	return {
		"ok": true,
		"mutated": false,
		"summary": "Личный осмотр карты выполнен (скрыто от других игроков).",
		"details": {"inspected_instance_id": inst_id}
	}


func _handle_equip_card(actor_seat: int, params: Dictionary) -> Dictionary:
	if state.phase != MatchState.PHASE_TURN_MAIN or state.active_seat != actor_seat:
		return _reject("ERROR_NOT_YOUR_MAIN_PHASE", "Экипировать предметы можно только в основную фазу своего хода.")

	var inst_id := str(params.get("instance_id", ""))
	var player: Dictionary = state.players[actor_seat]
	var hand: Array = player.get("hand", [])
	if not hand.has(inst_id):
		return _reject("ERROR_CARD_NOT_IN_HAND", "Предмет отсутствует в вашей руке.")

	var inst: Dictionary = state.card_instances.get(inst_id, {})
	var cid := str(inst.get("card_id", ""))
	var cdef: Dictionary = pack.card_defs.get(cid, {})
	if str(cdef.get("kind", "")) != "equipment":
		return _reject("ERROR_NOT_EQUIPMENT", "Эту карту нельзя экипировать в слот.")

	var slot := str(cdef.get("slot", "hand_1"))
	var equip_map: Dictionary = player.get("equipment", {})
	if equip_map.has(slot) and not str(equip_map[slot]).is_empty():
		return _reject("ERROR_SLOT_OCCUPIED", "Слот «%s» уже занят. Сначала снимите текущий предмет." % slot)

	hand.erase(inst_id)
	equip_map[slot] = inst_id
	player["equipment"] = equip_map
	inst["zone"] = "equipped"

	for op in cdef.get("effect", {}).get("operations", []):
		if str(op.get("op", "")) == "ADD_MODIFIER":
			_add_modifier(
				inst_id,
				str(cdef.get("title", cid)),
				"seat",
				str(actor_seat),
				str(op.get("stat", "combat_power")),
				int(op.get("delta", 0)),
				"WHILE_EQUIPPED",
				""
			)

	var vis: Dictionary = cdef.get("effect", {}).get("visibility", {})
	var pub := str(vis.get("observer_log", "{actor} экипирует предмет.")).replace("{actor}", str(player.get("name", "")))
	var own := str(vis.get("owner_log", pub))
	_append_journal(actor_seat, "PUBLIC", pub, own)
	return {"ok": true, "mutated": true, "summary": own}


func _handle_unequip_slot(actor_seat: int, params: Dictionary) -> Dictionary:
	if state.phase != MatchState.PHASE_TURN_MAIN or state.active_seat != actor_seat:
		return _reject("ERROR_NOT_YOUR_MAIN_PHASE", "Снимать экипировку можно только в основную фазу своего хода.")

	var slot := str(params.get("slot", ""))
	var player: Dictionary = state.players[actor_seat]
	var equip_map: Dictionary = player.get("equipment", {})
	if not equip_map.has(slot) or str(equip_map[slot]).is_empty():
		return _reject("ERROR_SLOT_EMPTY", "В слоте «%s» нет экипированного предмета." % slot)

	var inst_id := str(equip_map[slot])
	equip_map.erase(slot)
	(player["hand"] as Array).append(inst_id)
	state.card_instances[inst_id]["zone"] = "hand"

	# Remove ONLY permanent modifiers tied to this specific instance_id (preserves temporary/other modifiers)
	var kept: Array[Dictionary] = []
	for mod in state.active_modifiers:
		if not (str(mod.get("source_instance_id", "")) == inst_id and str(mod.get("duration", "")) == "WHILE_EQUIPPED"):
			kept.append(mod)
	state.active_modifiers = kept

	var cid := str(state.card_instances[inst_id].get("card_id", ""))
	var title := str(pack.card_defs.get(cid, {}).get("title", cid))
	_append_journal(
		actor_seat,
		"PUBLIC",
		"%s снимает «%s» в руку." % [str(player.get("name", "")), title],
		"Вы сняли «%s» обратно в руку." % title
	)
	return {"ok": true, "mutated": true, "summary": "Предмет снят."}


func _handle_search_room(actor_seat: int) -> Dictionary:
	if state.phase != MatchState.PHASE_TURN_MAIN or state.active_seat != actor_seat:
		return _reject("ERROR_NOT_YOUR_MAIN_PHASE", "Обыскивать комнату можно только в основную фазу своего хода.")
	if not state.pending_exploration.is_empty():
		return _reject("ERROR_EXPLORATION_PENDING", "Сначала разместите вытянутый тайл комнаты.")

	var player: Dictionary = state.players[actor_seat]
	var cur_key := str(player.get("cell_key", "0,0"))
	var cur_cell: Dictionary = state.board_cells.get(cur_key, {})
	if bool(cur_cell.get("is_entrance", false)):
		return _reject("ERROR_CANNOT_SEARCH_ENTRANCE", "Каменный вестибюль (Вход) нельзя обыскивать.")
	if state.searched_this_turn.has(cur_key):
		return _reject("ERROR_ALREADY_SEARCHED", "Эта комната уже была обыскана в текущем ходу.")

	var search_cost := int(pack.search_table.get("search_cost_move_points", 1))
	if int(player.get("move_points", 0)) < search_cost:
		return _reject("ERROR_NOT_ENOUGH_MOVE", "Для обыска комнаты требуется %d ОД." % search_cost)

	player["move_points"] = int(player.get("move_points", 0)) - search_cost
	state.searched_this_turn[cur_key] = true

	var raw_roll := state.next_die_roll(_rng)
	var room_mod := _get_room_stat_modifier(cur_cell, "search_roll")
	var total_roll := raw_roll + room_mod
	var outcome := pack.resolve_search_roll(total_roll)

	var title := str(outcome.get("title", "Обыск"))
	var desc := str(outcome.get("description", ""))
	var hp_delta := int(outcome.get("health_delta", 0))
	var gold_delta := int(outcome.get("gold_delta", 0))
	var draw_deck := str(outcome.get("draw_deck", ""))

	if gold_delta != 0:
		player["gold"] = maxi(0, int(player.get("gold", 0)) + gold_delta)
	if hp_delta != 0:
		player["health"] = clampi(int(player.get("health", 4)) + hp_delta, 0, int(player.get("max_health", 4)))
		if int(player["health"]) == 0:
			player["is_alive"] = false
	if not draw_deck.is_empty():
		_draw_card_to_hand(actor_seat, draw_deck)

	var msg := "%s обыскивает «%s» (бросок %d%+d = %d): %s — %s" % [
		str(player.get("name", "")),
		str(cur_cell.get("title", cur_key)),
		raw_roll,
		room_mod,
		total_roll,
		title,
		desc
	]
	_append_journal(actor_seat, "PUBLIC", msg, msg)
	_check_all_defeated()
	return {
		"ok": true,
		"mutated": true,
		"summary": "Обыск (%d): %s! %s" % [total_roll, title, desc],
		"details": {"raw_roll": raw_roll, "modified_roll": total_roll, "outcome": outcome}
	}


func _handle_sell_items_for_level(actor_seat: int, params: Dictionary) -> Dictionary:
	if state.phase != MatchState.PHASE_TURN_MAIN or state.active_seat != actor_seat:
		return _reject("ERROR_NOT_YOUR_MAIN_PHASE", "Продавать предметы и обменивать золото можно только в свой основной ход.")

	var player: Dictionary = state.players[actor_seat]
	# Spec §3 & §5: Level 10 CANNOT be bought with gold — only earned by defeating a monster!
	if int(player.get("level", 1)) >= 9:
		return _reject("ERROR_CANNOT_BUY_LEVEL_10", "Неотменяемое правило: 10-й уровень нельзя купить за золото — его можно взять только победой в бою!")

	var sell_ids: Array = params.get("instance_ids", [])
	var hand: Array = player.get("hand", [])
	var added_gold := 0
	for iid_v in sell_ids:
		var iid := str(iid_v)
		if not hand.has(iid):
			return _reject("ERROR_CARD_NOT_IN_HAND", "Предмет %s не находится в руке." % iid)
		var cid := str(state.card_instances.get(iid, {}).get("card_id", ""))
		var gval := int(pack.card_defs.get(cid, {}).get("gold_value", 0))
		if gval <= 0:
			return _reject("ERROR_ITEM_HAS_NO_GOLD_VALUE", "Карта «%s» не имеет золотой стоимости для продажи." % str(pack.card_defs.get(cid, {}).get("title", cid)))
		added_gold += gval

	var total_gold := int(player.get("gold", 0)) + added_gold
	if total_gold < 1000:
		# Still allow converting items to gold purse even if < 1000, or reject if nothing sold and gold < 1000
		if sell_ids.is_empty():
			return _reject("ERROR_NOT_ENOUGH_GOLD_FOR_LEVEL", "Для покупки уровня нужно 1000 золота (сейчас %d)." % total_gold)
		for iid_v in sell_ids:
			var iid := str(iid_v)
			hand.erase(iid)
			state.discard_pile.append(iid)
			state.card_instances[iid]["zone"] = "discard"
			state.card_instances[iid]["owner_seat"] = -1
		player["gold"] = total_gold
		var sell_msg := "%s продаёт снаряжение на %d золота (в кошеле %d золота)." % [str(player.get("name", "")), added_gold, total_gold]
		_append_journal(actor_seat, "PUBLIC", sell_msg, sell_msg)
		return {"ok": true, "mutated": true, "summary": sell_msg}

	for iid_v in sell_ids:
		var iid := str(iid_v)
		hand.erase(iid)
		state.discard_pile.append(iid)
		state.card_instances[iid]["zone"] = "discard"
		state.card_instances[iid]["owner_seat"] = -1

	var levels_gained := 0
	while total_gold >= 1000 and int(player.get("level", 1)) < 9:
		total_gold -= 1000
		player["level"] = int(player.get("level", 1)) + 1
		levels_gained += 1
	player["gold"] = total_gold

	var msg := "%s обменивает золото на +%d ур. (теперь Ур. %d, остаток %d золота)." % [
		str(player.get("name", "")),
		levels_gained,
		int(player.get("level", 1)),
		total_gold
	]
	_append_journal(actor_seat, "PUBLIC", msg, msg)
	return {"ok": true, "mutated": true, "summary": msg}


func _handle_challenge_boss(actor_seat: int) -> Dictionary:
	if state.phase != MatchState.PHASE_TURN_MAIN or state.active_seat != actor_seat:
		return _reject("ERROR_NOT_YOUR_MAIN_PHASE", "Вступить в бой с финальным боссом можно только в свой основной ход.")
	var player: Dictionary = state.players[actor_seat]
	if str(player.get("cell_key", "")) != "0,0":
		return _reject("ERROR_BOSS_AT_ENTRANCE_ONLY", "Финальный бой с боссом возможен только у Входа (0, 0)!")
	if int(player.get("level", 1)) < 10:
		return _reject("ERROR_LEVEL_10_REQUIRED", "Для вызова финального Стража врат необходимо достичь 10-го уровня победой над монстром!")

	# Ensure boss card is available even if already discarded earlier
	var has_boss_in_draw := false
	for cand in state.encounter_draw_pile:
		if str(state.card_instances[cand].get("card_id", "")) == "card_iron_warden":
			has_boss_in_draw = true
			break
	if not has_boss_in_draw:
		for iid in state.card_instances.keys():
			if str(state.card_instances[iid].get("card_id", "")) == "card_iron_warden":
				state.discard_pile.erase(iid)
				if not state.encounter_draw_pile.has(iid):
					state.encounter_draw_pile.append(iid)
					state.card_instances[iid]["zone"] = "draw_encounter"
				break

	return _spawn_encounter_combat(actor_seat, "0,0", "card_iron_warden")


func _handle_manipulate_tile(_actor_seat: int, params: Dictionary) -> Dictionary:
	var target_key := str(params.get("cell_key", "0,0"))
	if not state.board_cells.has(target_key):
		return _reject("ERROR_NO_SUCH_CELL", "Указанная комната не открыта на столе.")
	var cell: Dictionary = state.board_cells[target_key]
	# Spec §3 row 1 control example: Entrance cannot be moved or flipped by cards/effects
	if bool(cell.get("is_entrance", false)) or bool(cell.get("immovable", false)) or bool(cell.get("unflippable", false)):
		return _reject("ERROR_ENTRANCE_IMMUTABLE", "Неотменяемое ограничение правил: Вход нельзя сдвинуть или перевернуть.")
	return _reject("ERROR_EFFECT_REQUIRED", "Переворот комнаты допускается только конкретным разрешённым эффектом.")


func _handle_begin_exploration(actor_seat: int, params: Dictionary) -> Dictionary:
	if state.phase != MatchState.PHASE_TURN_MAIN or state.active_seat != actor_seat:
		return _reject("ERROR_NOT_YOUR_MAIN_PHASE", "Исследовать новые проходы можно только в основную фазу своего хода.")
	if not state.pending_exploration.is_empty():
		return _reject("ERROR_EXPLORATION_PENDING", "Сначала разместите уже открытый тайл комнаты «%s»." % str(state.pending_exploration.get("tile_id", "")))

	var dir := str(params.get("direction", ""))
	if not DIR_OFFSETS.has(dir):
		return _reject("ERROR_INVALID_DIRECTION", "Укажите направление N, E, S или W.")

	var player: Dictionary = state.players[actor_seat]
	var cur_key := str(player.get("cell_key", "0,0"))
	var cur_cell: Dictionary = state.board_cells[cur_key]
	var cur_link_id := str(cur_cell.get("links", {}).get(dir, "link_solid_wall"))
	var cur_link_def: Dictionary = pack.link_defs.get(cur_link_id, {})
	if not bool(cur_link_def.get("passable", false)):
		return _reject("ERROR_EXIT_BLOCKED", "В направлении %s глухая стена — проход невозможен." % dir)

	var move_cost := int(cur_link_def.get("move_cost", 1))
	if int(player.get("move_points", 0)) < move_cost:
		return _reject("ERROR_NOT_ENOUGH_MOVE", "Недостаточно очков движения (нужно %d, осталось %d)." % [move_cost, int(player.get("move_points", 0))])

	var cur_coords := MatchState.parse_cell_key(cur_key)
	var dest_coords: Vector2i = cur_coords + DIR_OFFSETS[dir]
	var dest_key := MatchState.cell_key(dest_coords)
	if state.board_cells.has(dest_key):
		return _reject("ERROR_CELL_ALREADY_OPEN", "Клетка %s уже открыта. Используйте обычное перемещение." % dest_key)

	if state.unrevealed_tile_stack.is_empty():
		return _reject("ERROR_TILE_STACK_EMPTY", "Запас закрытых комнат исчерпан.")

	var top_tile: Dictionary = state.unrevealed_tile_stack.pop_front()
	var tid := str(top_tile.get("tile_id", ""))
	var side_key := str(top_tile.get("active_side", "side_a"))
	var side_def: Dictionary = pack.room_tile_defs[tid][side_key]
	var room_title := str(side_def.get("title", tid))

	state.pending_exploration = {
		"owner_seat": actor_seat,
		"direction": dir,
		"from_key": cur_key,
		"dest_key": dest_key,
		"move_cost": move_cost,
		"tile_instance_id": str(top_tile.get("tile_instance_id", "")),
		"tile_id": tid,
		"side": side_key
	}

	_append_journal(
		actor_seat,
		"PUBLIC",
		"%s вытягивает комнату «%s» для клетки (%s) и выбирает поворот." % [str(player.get("name", "")), room_title, dest_key],
		"Вы открыли тайл «%s»! Поверните комнату [R], чтобы совместить двери, и кликните для установки." % room_title
	)

	return {
		"ok": true,
		"mutated": true,
		"summary": "Вытянут тайл «%s» — выберите поворот [R] и подтвердите установку." % room_title,
		"details": {"dest_key": dest_key, "tile_id": tid, "title": room_title}
	}


func _handle_commit_exploration(actor_seat: int, params: Dictionary) -> Dictionary:
	if state.pending_exploration.is_empty():
		return _reject("ERROR_NO_PENDING_EXPLORATION", "Нет открытого тайла комнаты для размещения.")
	if int(state.pending_exploration.get("owner_seat", -1)) != actor_seat:
		return _reject("ERROR_NOT_YOUR_EXPLORATION", "Разместить комнату должен игрок, который её открыл.")

	var rotation_deg := int(params.get("rotation_deg", 0))
	if not [0, 90, 180, 270].has(rotation_deg):
		return _reject("ERROR_INVALID_ROTATION", "Поворот тайла должен быть 0, 90, 180 или 270 градусов.")

	var dir := str(state.pending_exploration.get("direction", ""))
	var from_key := str(state.pending_exploration.get("from_key", "0,0"))
	var dest_key := str(state.pending_exploration.get("dest_key", "0,0"))
	var move_cost := int(state.pending_exploration.get("move_cost", 1))
	var tid := str(state.pending_exploration.get("tile_id", ""))
	var side_key := str(state.pending_exploration.get("side", "side_a"))
	var side_def: Dictionary = pack.room_tile_defs[tid][side_key]
	var rotated_links := _rotate_links(side_def.get("default_links", {}), rotation_deg)

	var opp_dir: String = OPPOSITE_DIR[dir]
	var incoming_link_id := str(rotated_links.get(opp_dir, "link_solid_wall"))
	if not bool(pack.link_defs.get(incoming_link_id, {}).get("passable", false)):
		return _reject(
			"ERROR_ILLEGAL_TILE_ORIENTATION",
			"Недопустимый поворот (%d°): проход со стороны %s упирается в глухую стену этой комнаты! Поверните тайл клавишей [R]." % [rotation_deg, opp_dir]
		)

	var dest_coords := MatchState.parse_cell_key(dest_key)
	state.board_cells[dest_key] = {
		"cell_key": dest_key,
		"coords": {"x": dest_coords.x, "y": dest_coords.y},
		"tile_instance_id": str(state.pending_exploration.get("tile_instance_id", "")),
		"tile_id": tid,
		"title": str(side_def.get("title", tid)),
		"side": side_key,
		"rotation_deg": rotation_deg,
		"is_entrance": false,
		"immovable": false,
		"unflippable": false,
		"links": rotated_links
	}
	state.pending_exploration = {}

	_move_player_to_cell(actor_seat, from_key, dest_key, move_cost)
	var room_title := str(side_def.get("title", tid))
	var player: Dictionary = state.players[actor_seat]
	_append_journal(
		actor_seat,
		"PUBLIC",
		"%s устанавливает «%s» (%d°) в клетке (%s) и входит внутрь." % [str(player.get("name", "")), room_title, rotation_deg, dest_key],
		"Вы установили «%s» (%d°) в (%s) и перешли в неё." % [room_title, rotation_deg, dest_key]
	)

	return {
		"ok": true,
		"mutated": true,
		"summary": "Комната «%s» установлена!" % room_title,
		"details": {"cell_key": dest_key, "tile_id": tid}
	}


func _handle_explore_and_move(actor_seat: int, params: Dictionary) -> Dictionary:
	if state.phase != MatchState.PHASE_TURN_MAIN or state.active_seat != actor_seat:
		return _reject("ERROR_NOT_YOUR_MAIN_PHASE", "Исследовать новые проходы можно только в основную фазу своего хода.")

	var dir := str(params.get("direction", ""))
	var rotation_deg := int(params.get("rotation_deg", 0))
	if not DIR_OFFSETS.has(dir):
		return _reject("ERROR_INVALID_DIRECTION", "Укажите направление N, E, S или W.")
	if not [0, 90, 180, 270].has(rotation_deg):
		return _reject("ERROR_INVALID_ROTATION", "Поворот тайла должен быть 0, 90, 180 или 270 градусов.")

	var player: Dictionary = state.players[actor_seat]
	var cur_key := str(player.get("cell_key", "0,0"))
	var cur_cell: Dictionary = state.board_cells[cur_key]
	var cur_link_id := str(cur_cell.get("links", {}).get(dir, "link_solid_wall"))
	var cur_link_def: Dictionary = pack.link_defs.get(cur_link_id, {})
	if not bool(cur_link_def.get("passable", false)):
		return _reject("ERROR_EXIT_BLOCKED", "В направлении %s глухая стена — проход невозможен." % dir)

	var move_cost := int(cur_link_def.get("move_cost", 1))
	if int(player.get("move_points", 0)) < move_cost:
		return _reject("ERROR_NOT_ENOUGH_MOVE", "Недостаточно очков движения (нужно %d, осталось %d)." % [move_cost, int(player.get("move_points", 0))])

	var cur_coords := MatchState.parse_cell_key(cur_key)
	var dest_coords: Vector2i = cur_coords + DIR_OFFSETS[dir]
	var dest_key := MatchState.cell_key(dest_coords)
	if state.board_cells.has(dest_key):
		return _reject("ERROR_CELL_ALREADY_OPEN", "Клетка %s уже открыта. Используйте обычное перемещение." % dest_key)

	if state.unrevealed_tile_stack.is_empty():
		return _reject("ERROR_TILE_STACK_EMPTY", "Запас закрытых комнат исчерпан.")

	# Peek top tile WITHOUT popping yet so illegal orientation does not leak or consume tile
	var top_tile: Dictionary = state.unrevealed_tile_stack[0]
	var tid := str(top_tile.get("tile_id", ""))
	var side_key := str(top_tile.get("active_side", "side_a"))
	var side_def: Dictionary = pack.room_tile_defs[tid][side_key]
	var rotated_links := _rotate_links(side_def.get("default_links", {}), rotation_deg)

	var opp_dir: String = OPPOSITE_DIR[dir]
	var incoming_link_id := str(rotated_links.get(opp_dir, "link_solid_wall"))
	if not bool(pack.link_defs.get(incoming_link_id, {}).get("passable", false)):
		return _reject(
			"ERROR_ILLEGAL_TILE_ORIENTATION",
			"Недопустимый поворот комнаты: вход со стороны %s упирается в глухую стену." % opp_dir
		)

	# Validated — commit tile placement & movement
	state.unrevealed_tile_stack.pop_front()
	state.board_cells[dest_key] = {
		"cell_key": dest_key,
		"coords": {"x": dest_coords.x, "y": dest_coords.y},
		"tile_instance_id": str(top_tile.get("tile_instance_id", "")),
		"tile_id": tid,
		"title": str(side_def.get("title", tid)),
		"side": side_key,
		"rotation_deg": rotation_deg,
		"is_entrance": false,
		"immovable": false,
		"unflippable": false,
		"links": rotated_links
	}

	_move_player_to_cell(actor_seat, cur_key, dest_key, move_cost)
	var room_title := str(side_def.get("title", tid))
	_append_journal(
		actor_seat,
		"PUBLIC",
		"%s открывает комнату «%s» в клетке (%s) и входит в неё." % [str(player.get("name", "")), room_title, dest_key],
		"Вы открыли комнату «%s» (%s) и перешли в неё." % [room_title, dest_key]
	)

	var auto_spawn := bool(params.get("spawn_encounter", false))
	if auto_spawn and not state.encounter_draw_pile.is_empty():
		return _spawn_encounter_combat(actor_seat, dest_key)

	return {
		"ok": true,
		"mutated": true,
		"summary": "Открыта комната «%s» (%s)." % [room_title, dest_key],
		"details": {"cell_key": dest_key, "tile_id": tid}
	}


func _handle_move_step(actor_seat: int, params: Dictionary) -> Dictionary:
	if state.phase != MatchState.PHASE_TURN_MAIN or state.active_seat != actor_seat:
		return _reject("ERROR_NOT_YOUR_MAIN_PHASE", "Перемещаться можно только в основную фазу своего хода.")

	var dir := str(params.get("direction", ""))
	if not DIR_OFFSETS.has(dir):
		return _reject("ERROR_INVALID_DIRECTION", "Укажите направление N, E, S или W.")

	var player: Dictionary = state.players[actor_seat]
	var cur_key := str(player.get("cell_key", "0,0"))
	var dest_coords: Vector2i = MatchState.parse_cell_key(cur_key) + DIR_OFFSETS[dir]
	var dest_key := MatchState.cell_key(dest_coords)
	if not state.board_cells.has(dest_key):
		return _reject("ERROR_CELL_UNEXPLORED", "В направлении %s ещё нет открытой комнаты — выберите действие исследования." % dir)

	var cur_cell: Dictionary = state.board_cells[cur_key]
	var dest_cell: Dictionary = state.board_cells[dest_key]
	var out_link := str(cur_cell.get("links", {}).get(dir, "link_solid_wall"))
	var in_link := str(dest_cell.get("links", {}).get(OPPOSITE_DIR[dir], "link_solid_wall"))
	if not bool(pack.link_defs.get(out_link, {}).get("passable", false)) or not bool(pack.link_defs.get(in_link, {}).get("passable", false)):
		return _reject("ERROR_PASSAGE_BLOCKED", "Между комнатами нет сквозного прохода.")

	var cost := maxi(
		int(pack.link_defs.get(out_link, {}).get("move_cost", 1)),
		int(pack.link_defs.get(in_link, {}).get("move_cost", 1))
	)
	if int(player.get("move_points", 0)) < cost:
		return _reject("ERROR_NOT_ENOUGH_MOVE", "Недостаточно очков движения (нужно %d)." % cost)

	_move_player_to_cell(actor_seat, cur_key, dest_key, cost)
	var dest_title := str(dest_cell.get("title", dest_key))
	_append_journal(
		actor_seat,
		"PUBLIC",
		"%s переходит в «%s» (%s)." % [str(player.get("name", "")), dest_title, dest_key],
		"Вы перешли в «%s» (%s)." % [dest_title, dest_key]
	)
	return {"ok": true, "mutated": true, "summary": "Переход выполнен."}


func _handle_start_combat(actor_seat: int, params: Dictionary) -> Dictionary:
	if state.phase != MatchState.PHASE_TURN_MAIN or state.active_seat != actor_seat:
		return _reject("ERROR_NOT_YOUR_MAIN_PHASE", "Начать столкновение можно только в свой основной ход.")
	var cur_key := str(state.players[actor_seat].get("cell_key", "0,0"))

	# If a roaming monster is already in this room, fight it first!
	for tok_id in state.roaming_monsters.keys():
		var rm: Dictionary = state.roaming_monsters[tok_id]
		if str(rm.get("cell_key", "")) == cur_key:
			var cid := str(rm.get("card_id", ""))
			var cdef: Dictionary = pack.card_defs.get(cid, {})
			state.active_combat = {
				"combat_id": "cmb_v%d" % state.version,
				"fighter_seat": actor_seat,
				"cell_key": cur_key,
				"roaming_token_id": str(tok_id),
				"creature_instance_id": str(rm.get("instance_id", "")),
				"creature_card_id": cid,
				"creature_title": str(rm.get("title", cid)),
				"creature_base_power": int(rm.get("base_power", 4)),
				"reward_levels": int(cdef.get("reward_levels", 1)),
				"reward_loot": int(cdef.get("reward_loot", 1)),
				"fail_health_loss": int(cdef.get("fail_health_loss", 1)),
				"is_boss": bool(rm.get("is_boss", false))
			}
			state.phase = MatchState.PHASE_COMBAT_REACTION
			_open_reaction_window("COMBAT_REACTION", actor_seat)
			var msg := "%s атакует бродячего монстра «%s» в комнате (%s)!" % [str(state.players[actor_seat].get("name", "")), str(rm.get("title", "")), cur_key]
			_append_journal(actor_seat, "PUBLIC", msg, msg)
			return {"ok": true, "mutated": true, "summary": msg, "details": {"combat": compute_combat_breakdown()}}

	var forced_card_id := str(params.get("creature_card_id", ""))
	return _spawn_encounter_combat(actor_seat, cur_key, forced_card_id)


func _spawn_encounter_combat(actor_seat: int, cell_key: String, forced_card_id: String = "") -> Dictionary:
	var chosen_inst_id := ""
	if not forced_card_id.is_empty():
		for i in range(state.encounter_draw_pile.size()):
			var cand := state.encounter_draw_pile[i]
			if str(state.card_instances[cand].get("card_id", "")) == forced_card_id:
				chosen_inst_id = cand
				state.encounter_draw_pile.remove_at(i)
				break

	if chosen_inst_id.is_empty():
		for i in range(state.encounter_draw_pile.size()):
			var cand := state.encounter_draw_pile[i]
			var cid := str(state.card_instances[cand].get("card_id", ""))
			if not bool(pack.card_defs.get(cid, {}).get("is_boss", false)):
				chosen_inst_id = cand
				state.encounter_draw_pile.remove_at(i)
				break

	if chosen_inst_id.is_empty():
		return _reject("ERROR_NO_ENCOUNTERS_LEFT", "В колоде столкновений нет доступных существ.")

	state.card_instances[chosen_inst_id]["zone"] = "active_combat"
	var cid := str(state.card_instances[chosen_inst_id].get("card_id", ""))
	var cdef: Dictionary = pack.card_defs[cid]

	state.active_combat = {
		"combat_id": "cmb_v%d" % state.version,
		"fighter_seat": actor_seat,
		"cell_key": cell_key,
		"creature_instance_id": chosen_inst_id,
		"creature_card_id": cid,
		"creature_title": str(cdef.get("title", cid)),
		"creature_base_power": int(cdef.get("base_power", 4)),
		"reward_levels": int(cdef.get("reward_levels", 1)),
		"reward_loot": int(cdef.get("reward_loot", 1)),
		"fail_health_loss": int(cdef.get("fail_health_loss", 1)),
		"is_boss": bool(cdef.get("is_boss", false))
	}

	state.phase = MatchState.PHASE_COMBAT_REACTION
	_open_reaction_window("COMBAT_REACTION", actor_seat)

	var actor_name := str(state.players[actor_seat].get("name", ""))
	var creature_title := str(cdef.get("title", cid))
	_append_journal(
		actor_seat,
		"PUBLIC",
		"%s вступает в бой с «%s» (сила %d)! Открыто окно реакций." % [actor_name, creature_title, int(cdef.get("base_power", 4))],
		"Вы вступили в бой с «%s» (сила %d). Сыграйте боевую карту или нажмите «Пас»." % [creature_title, int(cdef.get("base_power", 4))]
	)
	return {
		"ok": true,
		"mutated": true,
		"summary": "Начался бой с «%s». Ожидаются реакции участников." % creature_title,
		"details": {"combat": compute_combat_breakdown()}
	}


func _handle_play_card(actor_seat: int, params: Dictionary) -> Dictionary:
	var inst_id := str(params.get("instance_id", ""))
	var player: Dictionary = state.players[actor_seat]
	var hand: Array = player.get("hand", [])
	if not hand.has(inst_id):
		return _reject("ERROR_CARD_NOT_IN_HAND", "Выбранная карта отсутствует в вашей руке.")

	var inst: Dictionary = state.card_instances.get(inst_id, {})
	var cid := str(inst.get("card_id", ""))
	var cdef: Dictionary = pack.card_defs.get(cid, {})
	var eff: Dictionary = cdef.get("effect", {})
	var req_window := str(eff.get("window", ""))

	# Window & permission validation
	if req_window == "TURN_MAIN":
		if state.phase != MatchState.PHASE_TURN_MAIN or state.active_seat != actor_seat:
			return _reject("ERROR_INVALID_WINDOW", "Карту «%s» можно разыграть только в основную фазу своего хода." % str(cdef.get("title", cid)))
	elif req_window == "COMBAT_REACTION":
		if state.phase != MatchState.PHASE_COMBAT_REACTION or state.active_combat.is_empty():
			return _reject("ERROR_INVALID_WINDOW", "Карта «%s» применяется только в окне реакции активного боя." % str(cdef.get("title", cid)))
	elif req_window == "EQUIP_MAIN":
		return _handle_equip_card(actor_seat, params)
	else:
		return _reject("ERROR_UNPLAYABLE_CARD", "Эту карту нельзя разыграть напрямую из руки.")

	# Target validation BEFORE paying cost (Addendum §5: vanished/invalid target never charges cost)
	var cond: Dictionary = eff.get("condition", {})
	var target_type := str(cond.get("target_type", ""))
	var target_side := str(params.get("target_side", ""))
	if target_type == "combat_side":
		if state.active_combat.is_empty() or not ["player", "creature"].has(target_side):
			return _reject("ERROR_INVALID_TARGET", "Укажите допустимую сторону активного боя: player или creature.")
		if not str(params.get("combat_id", state.active_combat.get("combat_id", ""))).is_empty():
			if str(params.get("combat_id", "")) != "" and str(params.get("combat_id", "")) != str(state.active_combat.get("combat_id", "")):
				return _reject("ERROR_TARGET_VANISHED", "Бой, выбранный целью, уже завершился. Карта не потрачена.")

	# Pay cost
	var cost: Dictionary = eff.get("cost", {})
	var gold_cost := int(cost.get("gold", 0))
	var move_cost := int(cost.get("move_points", 0))
	if int(player.get("gold", 0)) < gold_cost or int(player.get("move_points", 0)) < move_cost:
		return _reject("ERROR_INSUFFICIENT_RESOURCES", "Недостаточно ресурсов для оплаты стоимости карты.")

	player["gold"] = int(player.get("gold", 0)) - gold_cost
	player["move_points"] = int(player.get("move_points", 0)) - move_cost

	if bool(cost.get("discard_self", true)):
		hand.erase(inst_id)
		state.discard_pile.append(inst_id)
		inst["zone"] = "discard"
		inst["owner_seat"] = -1

	# Execute data-driven operations
	var extra_details: Dictionary = {}
	var duration := str(eff.get("duration", "INSTANT"))
	for op in eff.get("operations", []):
		var op_name := str(op.get("op", ""))
		match op_name:
			"INSPECT_AVAILABLE_EXITS":
				var c_key := str(player.get("cell_key", "0,0"))
				var c_cell: Dictionary = state.board_cells[c_key]
				var passable_dirs: Array[String] = []
				for d in DIR_ORDER:
					var lid := str(c_cell.get("links", {}).get(d, "link_solid_wall"))
					if bool(pack.link_defs.get(lid, {}).get("passable", false)):
						passable_dirs.append(d)
				extra_details["passable_exits"] = passable_dirs
			"ADD_MODIFIER":
				_add_modifier(
					inst_id,
					str(cdef.get("title", cid)),
					"combat_side" if target_type == "combat_side" else "seat",
					target_side if target_type == "combat_side" else str(actor_seat),
					str(op.get("stat", "combat_power")),
					int(op.get("delta", 0)),
					duration,
					str(player.get("cell_key", "0,0"))
				)

	# Re-open reaction responses for all alive seats after a new combat reaction is played
	if state.phase == MatchState.PHASE_COMBAT_REACTION:
		_open_reaction_window("COMBAT_REACTION", actor_seat)
		extra_details["combat"] = compute_combat_breakdown()

	var vis: Dictionary = eff.get("visibility", {})
	var pub := str(vis.get("observer_log", "{actor} разыгрывает карту.")).replace("{actor}", str(player.get("name", "")))
	var own := str(vis.get("owner_log", pub))
	_append_journal(actor_seat, "PUBLIC", pub, own)

	return {
		"ok": true,
		"mutated": true,
		"summary": own,
		"details": extra_details
	}


func _handle_pass_reaction(actor_seat: int) -> Dictionary:
	if state.phase != MatchState.PHASE_COMBAT_REACTION or state.reaction_window.is_empty():
		return _reject("ERROR_NO_REACTION_WINDOW", "Сейчас нет активного окна реакции.")

	var pending: Array = state.reaction_window.get("pending_seats", [])
	if not pending.has(actor_seat):
		return _reject("ERROR_ALREADY_PASSED", "Ваш пас в текущем окне реакции уже учтён.")

	pending.erase(actor_seat)
	var passed: Array = state.reaction_window.get("passed_seats", [])
	if not passed.has(actor_seat):
		passed.append(actor_seat)

	var actor_name := str(state.players[actor_seat].get("name", ""))
	_append_journal(
		actor_seat,
		"PUBLIC",
		"%s пасует в окне реакции." % actor_name,
		"Вы спасовали в окне реакции."
	)

	if pending.is_empty():
		var combat_summary := _resolve_active_combat()
		return {
			"ok": true,
			"mutated": true,
			"summary": combat_summary.summary,
			"details": combat_summary
		}

	return {
		"ok": true,
		"mutated": true,
		"summary": "Пас принят. Ожидаем остальных участников.",
		"details": {"pending_seats": pending.duplicate()}
	}


func _resolve_active_combat() -> Dictionary:
	var breakdown := compute_combat_breakdown()
	var fighter_seat := int(state.active_combat.get("fighter_seat", -1))
	var fighter: Dictionary = state.players[fighter_seat]
	var fighter_name := str(fighter.get("name", ""))
	var creature_title := str(state.active_combat.get("creature_title", "Существо"))
	var creature_inst := str(state.active_combat.get("creature_instance_id", ""))
	var won := bool(breakdown.get("player_winning", false))
	var summary_text := ""

	if won:
		var defeated_roaming_id := str(state.active_combat.get("roaming_token_id", ""))
		if not defeated_roaming_id.is_empty():
			state.roaming_monsters.erase(defeated_roaming_id)

		var reward_lvl := int(state.active_combat.get("reward_levels", 1))
		var reward_loot := int(state.active_combat.get("reward_loot", 1))
		# Level 10 allowed ONLY by defeating a monster (Spec §3)
		fighter["level"] = mini(10, int(fighter.get("level", 1)) + reward_lvl)
		var drawn_loot := 0
		for _i in range(reward_loot):
			if _draw_card_to_hand(fighter_seat, "loot"):
				drawn_loot += 1

		if bool(state.active_combat.get("is_boss", false)) and int(fighter.get("level", 1)) >= 10:
			state.phase = MatchState.PHASE_FINISHED
			state.match_result = {
				"outcome": "SOLO_VICTORY",
				"winners": [fighter_seat],
				"reason": "%s побеждает финального босса у Входа на 10-м уровне!" % fighter_name
			}
			summary_text = state.match_result.reason
		else:
			summary_text = "Победа в бою! %s (%d > %d) одолевает «%s»: +%d ур., +%d троф." % [
				fighter_name,
				int(breakdown.player_total),
				int(breakdown.creature_total),
				creature_title,
				reward_lvl,
				drawn_loot
			]
			if not creature_inst.is_empty() and state.card_instances.has(creature_inst):
				state.discard_pile.append(creature_inst)
				state.card_instances[creature_inst]["zone"] = "discard"
	else:
		# Monster survives on the board as a roaming figure in this room!
		var existing_token_id := str(state.active_combat.get("roaming_token_id", ""))
		if existing_token_id.is_empty() and not bool(state.active_combat.get("is_boss", false)):
			var tok_id := "mob_%d" % state.next_monster_seq
			state.next_monster_seq += 1
			state.roaming_monsters[tok_id] = {
				"token_id": tok_id,
				"card_id": str(state.active_combat.get("creature_card_id", "")),
				"instance_id": creature_inst,
				"title": creature_title,
				"base_power": int(state.active_combat.get("creature_base_power", 4)),
				"cell_key": str(state.active_combat.get("cell_key", "0,0")),
				"is_boss": false
			}
			if not creature_inst.is_empty() and state.card_instances.has(creature_inst):
				state.card_instances[creature_inst]["zone"] = "roaming_board"

		# Run away roll (1d6 >= 5 escapes, otherwise suffer health loss)
		var roll := state.next_die_roll(_rng)
		var cur_cell: Dictionary = state.board_cells.get(str(fighter.get("cell_key", "0,0")), {})
		var run_mod := _get_room_stat_modifier(cur_cell, "run_away_roll")
		var total_run := roll + run_mod
		if total_run >= 5:
			summary_text = "Силы не хватило (%d <= %d), но %s успешно сбегает от «%s» (бросок %d)! Монстр остаётся в комнате." % [
				int(breakdown.player_total),
				int(breakdown.creature_total),
				fighter_name,
				creature_title,
				total_run
			]
		else:
			var dmg := int(state.active_combat.get("fail_health_loss", 1))
			fighter["health"] = maxi(0, int(fighter.get("health", 4)) - dmg)
			summary_text = "Поражение (%d <= %d) и неудачный побег (бросок %d): %s теряет %d ОЗ." % [
				int(breakdown.player_total),
				int(breakdown.creature_total),
				total_run,
				fighter_name,
				dmg
			]
			if int(fighter["health"]) == 0:
				fighter["is_alive"] = false
				summary_text += " Персонаж погиб!"

	# Expire UNTIL_END_OF_COMBAT modifiers while keeping WHILE_EQUIPPED intact
	_expire_modifiers_by_duration("UNTIL_END_OF_COMBAT")

	state.active_combat = {}
	state.reaction_window = {}
	if state.phase != MatchState.PHASE_FINISHED:
		state.phase = MatchState.PHASE_TURN_MAIN

	_append_journal(fighter_seat, "PUBLIC", summary_text, summary_text)
	_check_all_defeated()

	return {
		"won": won,
		"breakdown": breakdown,
		"summary": summary_text
	}


func _check_all_defeated() -> void:
	var any_alive := false
	for s in state.seat_order:
		if bool(state.players[s].get("is_alive", false)):
			any_alive = true
			break
	if not any_alive and state.phase != MatchState.PHASE_FINISHED:
		state.phase = MatchState.PHASE_FINISHED
		state.match_result = {
			"outcome": "ALL_DEFEATED",
			"winners": [],
			"reason": "Все искатели погибли одновременно. Партия проиграна."
		}
		_append_journal(-1, "PUBLIC", state.match_result.reason, "")


func _handle_end_turn(actor_seat: int) -> Dictionary:
	if state.phase != MatchState.PHASE_TURN_MAIN or state.active_seat != actor_seat:
		return _reject("ERROR_NOT_YOUR_TURN", "Завершить ход может только активный игрок в основную фазу.")
	if not state.pending_exploration.is_empty():
		return _reject("ERROR_EXPLORATION_PENDING", "Сначала разместите вытянутый тайл комнаты на столе!")

	_expire_modifiers_by_duration("UNTIL_END_OF_TURN")
	state.searched_this_turn.clear()

	# 1. Hand Limit & Charity (Spec §3 p.7/20: max 5 cards in hand; excess passed to lowest-level alive rival or discarded)
	_enforce_hand_limit_charity(actor_seat)

	# 2. Monster Phase (Spec §3 p.13-14: roll arrow color die and move roaming monsters along room arrows; never stop permanently on Entrance!)
	_execute_monster_phase()

	# 3. Advance to next seat
	var cur_pos := state.seat_order.find(actor_seat)
	var next_pos := (cur_pos + 1) % state.seat_order.size()
	var next_seat := state.seat_order[next_pos]
	state.active_seat = next_seat

	var next_player: Dictionary = state.players[next_seat]
	if not bool(next_player.get("is_alive", true)):
		next_player["is_alive"] = true
		next_player["health"] = int(next_player.get("max_health", 4))
		next_player["cell_key"] = "0,0"

	next_player["move_points"] = 3
	_draw_card_to_hand(next_seat, "tactic")

	var msg := "Ход переходит к участнику %s (получена карта тактики, ОД восстановлены до 3)." % str(next_player.get("name", ""))
	_append_journal(next_seat, "PUBLIC", msg, "Ваш ход! Очки движения: 3.")
	return {"ok": true, "mutated": true, "summary": msg}


func _enforce_hand_limit_charity(actor_seat: int) -> void:
	var player: Dictionary = state.players[actor_seat]
	var hand: Array = player.get("hand", [])
	var limit := 5
	if hand.size() <= limit:
		return

	var min_lvl := 999
	var recipients: Array[int] = []
	var my_lvl := int(player.get("level", 1))
	for s in state.seat_order:
		if s == actor_seat or not bool(state.players[s].get("is_alive", false)):
			continue
		var sl := int(state.players[s].get("level", 1))
		if sl < my_lvl:
			if sl < min_lvl:
				min_lvl = sl
				recipients = [s]
			elif sl == min_lvl:
				recipients.append(s)

	var rr_idx := 0
	while hand.size() > limit:
		var excess_iid := str(hand.pop_back())
		if not recipients.is_empty():
			var rec_seat := recipients[rr_idx % recipients.size()]
			rr_idx += 1
			(state.players[rec_seat]["hand"] as Array).append(excess_iid)
			state.card_instances[excess_iid]["owner_seat"] = rec_seat
			_append_journal(
				actor_seat,
				"PUBLIC",
				"%s передаёт лишнюю карту по правилу лимита руки игроку %s." % [str(player.get("name", "")), str(state.players[rec_seat].get("name", ""))],
				"Лимит руки (5): лишняя карта передана игроку с меньшим уровнем."
			)
		else:
			state.discard_pile.append(excess_iid)
			state.card_instances[excess_iid]["zone"] = "discard"
			state.card_instances[excess_iid]["owner_seat"] = -1
			_append_journal(actor_seat, "PUBLIC", "%s сбрасывает лишнюю карту (лимит руки 5)." % str(player.get("name", "")), "Лимит руки (5): лишняя карта сброшена.")


func _execute_monster_phase() -> void:
	if state.roaming_monsters.is_empty():
		return
	var die_val := state.next_die_roll(_rng)
	var arrow_color := "red" if die_val <= 2 else ("green" if die_val <= 4 else "blue")
	var tok_ids := state.roaming_monsters.keys()
	tok_ids.sort()

	for tok_id in tok_ids:
		var mob: Dictionary = state.roaming_monsters[tok_id]
		var start_key := str(mob.get("cell_key", "0,0"))
		var cur_cell: Dictionary = state.board_cells.get(start_key, {})
		if cur_cell.is_empty():
			continue
		var move_dir := _get_rotated_room_arrow(cur_cell, arrow_color)
		if move_dir.is_empty():
			continue

		var next_key := _step_monster_if_passable(start_key, move_dir)
		if next_key.is_empty():
			continue

		# Spec §3 p.13-14: Monsters cannot stop permanently on Entrance (0,0) — continue straight or bounce back!
		if next_key == "0,0":
			var through_key := _step_monster_if_passable("0,0", move_dir)
			if not through_key.is_empty() and through_key != "0,0":
				next_key = through_key
			else:
				next_key = start_key # No legal exit beyond Entrance -> stays in original room

		if next_key != start_key:
			mob["cell_key"] = next_key
			_append_journal(
				-1,
				"PUBLIC",
				"Фаза монстров (%s стрелка): «%s» перемещается из (%s) в (%s)." % [arrow_color, str(mob.get("title", "")), start_key, next_key],
				""
			)


func _get_rotated_room_arrow(cell: Dictionary, arrow_color: String) -> String:
	if bool(cell.get("is_entrance", false)):
		return ""
	var tid := str(cell.get("tile_id", ""))
	var side_key := str(cell.get("side", "side_a"))
	var arrows: Dictionary = pack.room_tile_defs.get(tid, {}).get(side_key, {}).get("arrows", {})
	var base_dir := str(arrows.get(arrow_color, ""))
	if not DIR_ORDER.has(base_dir):
		return ""
	var rot_steps := ((int(cell.get("rotation_deg", 0)) / 90) % 4 + 4) % 4
	var idx := DIR_ORDER.find(base_dir)
	return DIR_ORDER[(idx + rot_steps) % 4]


func _step_monster_if_passable(from_key: String, dir: String) -> String:
	var dest_coords: Vector2i = MatchState.parse_cell_key(from_key) + DIR_OFFSETS.get(dir, Vector2i.ZERO)
	var dest_key := MatchState.cell_key(dest_coords)
	if not state.board_cells.has(dest_key):
		return ""
	var from_cell: Dictionary = state.board_cells[from_key]
	var dest_cell: Dictionary = state.board_cells[dest_key]
	var out_l := str(from_cell.get("links", {}).get(dir, "link_solid_wall"))
	var in_l := str(dest_cell.get("links", {}).get(OPPOSITE_DIR[dir], "link_solid_wall"))
	if not bool(pack.link_defs.get(out_l, {}).get("passable", false)) or not bool(pack.link_defs.get(in_l, {}).get("passable", false)):
		return ""
	return dest_key


func _open_reaction_window(window_type: String, trigger_actor: int) -> void:
	var pending: Array[int] = []
	for seat in state.seat_order:
		if bool(state.players[seat].get("is_alive", false)):
			pending.append(seat)
	state.reaction_window = {
		"window_id": "rw_v%d" % state.version,
		"window_type": window_type,
		"trigger_actor": trigger_actor,
		"pending_seats": pending,
		"passed_seats": []
	}


func _move_player_to_cell(seat: int, from_key: String, to_key: String, cost: int) -> void:
	var player: Dictionary = state.players[seat]
	player["move_points"] = int(player.get("move_points", 0)) - cost
	player["cell_key"] = to_key
	if from_key != to_key:
		var kept: Array[Dictionary] = []
		for mod in state.active_modifiers:
			var is_leaving_mod := (
				str(mod.get("duration", "")) == "UNTIL_LEAVE_ROOM"
				and str(mod.get("target_type", "")) == "seat"
				and int(str(mod.get("target_id", "-1"))) == seat
				and str(mod.get("room_key", "")) == from_key
			)
			if not is_leaving_mod:
				kept.append(mod)
		state.active_modifiers = kept


func _add_modifier(src_inst: String, src_title: String, t_type: String, t_id: String, stat: String, delta: int, duration: String, room_key: String) -> void:
	state.active_modifiers.append({
		"modifier_id": "mod_%d" % state.next_modifier_seq,
		"source_instance_id": src_inst,
		"source_title": src_title,
		"target_type": t_type,
		"target_id": t_id,
		"stat": stat,
		"delta": delta,
		"duration": duration,
		"room_key": room_key
	})
	state.next_modifier_seq += 1


func _expire_modifiers_by_duration(duration_key: String) -> void:
	var kept: Array[Dictionary] = []
	for mod in state.active_modifiers:
		if str(mod.get("duration", "")) != duration_key:
			kept.append(mod)
	state.active_modifiers = kept


func _get_room_stat_modifier(room_cell: Dictionary, stat_name: String) -> int:
	if room_cell.is_empty() or bool(room_cell.get("is_entrance", false)):
		return 0
	var tid := str(room_cell.get("tile_id", ""))
	var side_key := str(room_cell.get("side", "side_a"))
	var side_def: Dictionary = pack.room_tile_defs.get(tid, {}).get(side_key, {})
	var eff = side_def.get("effect", null)
	if typeof(eff) == TYPE_DICTIONARY and str(eff.get("stat", "")) == stat_name:
		return int(eff.get("delta", 0))
	return 0


static func _rotate_links(default_links: Dictionary, rotation_deg: int) -> Dictionary:
	var steps := ((rotation_deg / 90) % 4 + 4) % 4
	var out: Dictionary = {}
	for i in range(4):
		var src_dir := DIR_ORDER[i]
		var dst_dir := DIR_ORDER[(i + steps) % 4]
		out[dst_dir] = str(default_links.get(src_dir, "link_solid_wall"))
	return out


func _draw_card_to_hand(seat: int, deck_type: String) -> bool:
	var pile: Array[String] = state.tactic_draw_pile if deck_type == "tactic" else state.loot_draw_pile
	if pile.is_empty():
		# Recycle matching cards from discard pile if draw pile ran out (Addendum §5: never create infinite copies)
		var recycled: Array[String] = []
		var remain_discard: Array[String] = []
		for iid in state.discard_pile:
			if str(state.card_instances[iid].get("deck", "")) == deck_type:
				recycled.append(iid)
				state.card_instances[iid]["zone"] = "draw_" + deck_type
			else:
				remain_discard.append(iid)
		state.discard_pile = remain_discard
		_shuffle_strings(recycled)
		pile.append_array(recycled)

	if pile.is_empty():
		return false

	var drawn_id: String = pile.pop_front()
	(state.players[seat]["hand"] as Array).append(drawn_id)
	state.card_instances[drawn_id]["zone"] = "hand"
	state.card_instances[drawn_id]["owner_seat"] = seat
	return true


func _append_journal(owner_seat: int, visibility: String, public_text: String, owner_text: String) -> void:
	state.journal.append({
		"seq": state.journal.size() + 1,
		"owner_seat": owner_seat,
		"visibility": visibility,
		"public_text": public_text,
		"owner_text": owner_text
	})


func _shuffle_strings(arr: Array[String]) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := _rng.randi_range(0, i)
		var tmp := arr[i]
		arr[i] = arr[j]
		arr[j] = tmp


func _shuffle_array(arr: Array[Dictionary]) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := _rng.randi_range(0, i)
		var tmp := arr[i]
		arr[i] = arr[j]
		arr[j] = tmp


static func _reject(code: String, reason: String) -> Dictionary:
	return {
		"ok": false,
		"error_code": code,
		"reason": reason
	}
