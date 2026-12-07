extends SceneTree

const MANIFEST_PATH := "res://data/packs/test_pack/manifest.json"

var _passed: int = 0
var _failed: int = 0


func _init() -> void:
	print("=== Tabletop Dungeon Quest — Headless Rules & Content Tests (A0 / A1) ===")
	_test_a0_pack_validation_and_exact_mode_guard()
	_test_a1_combat_reaction_chain_and_expiry()
	_test_a1_duplicate_command_idempotency()
	_test_a1_permanent_vs_temp_modifiers()
	_test_a1_private_projection_and_inspect_no_leak()
	_test_a1_entrance_immutable_and_illegal_explore_no_leak()
	_test_a1_two_step_tile_reveal_rotate_and_commit()
	_test_a1_mid_reaction_save_restore()
	_test_prerelease_search_gold_boss_and_monster_phase()

	print("=== Summary: %d passed, %d failed ===" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _assert(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
		print("  [PASS] " + msg)
	else:
		_failed += 1
		printerr("  [FAIL] " + msg)


func _make_clean_engine(scripted_rolls: Array[int] = [6]) -> RulesEngine:
	var res := ContentPack.load_from_manifest(MANIFEST_PATH)
	var pack: ContentPack = res.pack
	var m := RulesEngine.create_match(pack, {
		"rules_mode": "test_sandbox",
		"seed": 777,
		"shuffle_decks": false,
		"deal_initial_hands": false,
		"scripted_rolls": scripted_rolls,
		"seats": [
			{"seat": 0, "name": "Алиса", "color_id": "amber", "marker": "A"},
			{"seat": 1, "name": "Борис", "color_id": "cobalt", "marker": "B"}
		]
	})
	return m.engine


func _give_card_by_def(engine: RulesEngine, seat: int, card_id: String) -> String:
	for iid in engine.state.card_instances.keys():
		var rec: Dictionary = engine.state.card_instances[iid]
		if str(rec.get("card_id", "")) == card_id and str(rec.get("zone", "")).begins_with("draw_"):
			engine.state.tactic_draw_pile.erase(iid)
			engine.state.loot_draw_pile.erase(iid)
			engine.state.encounter_draw_pile.erase(iid)
			(engine.state.players[seat]["hand"] as Array).append(iid)
			rec["zone"] = "hand"
			rec["owner_seat"] = seat
			return str(iid)
	return ""


func _test_a0_pack_validation_and_exact_mode_guard() -> void:
	print("\n-> A0: ContentPack schema & rights guard")
	var res := ContentPack.load_from_manifest(MANIFEST_PATH)
	_assert(res.ok and res.pack != null, "Test pack loads with zero validation errors")
	var pack: ContentPack = res.pack
	_assert(str(pack.manifest.get("catalog_status", "")) == "test", "Catalog is explicitly marked 'test'")
	_assert(pack.card_defs.size() == 6 and pack.room_tile_defs.size() == 5, "Test pack contains 6 cards and 5 dual-sided rooms")

	var exact_try := RulesEngine.create_match(pack, {
		"rules_mode": "exact",
		"seats": [{"seat": 0, "name": "P1"}, {"seat": 1, "name": "P2"}]
	})
	_assert(not exact_try.ok, "Test pack refuses to start in 'exact' rules mode")


func _test_a1_combat_reaction_chain_and_expiry() -> void:
	print("\n-> A1: Combat -> Reaction Window -> Resolution -> Expiry")
	var engine := _make_clean_engine([2])
	var patch_iid := _give_card_by_def(engine, 0, "card_lining_patch") # +3
	var rust_iid := _give_card_by_def(engine, 1, "card_rust_powder")   # -2

	# Player 0 (level 1) starts combat against Clockwork Beetle (power 4)
	var r1 := engine.submit_action({
		"actor_seat": 0,
		"action_key": "cmd_start_cmb",
		"expected_version": engine.state.version,
		"type": "START_TEST_COMBAT",
		"params": {"creature_card_id": "card_clockwork_beetle"}
	})
	_assert(r1.ok and engine.state.phase == MatchState.PHASE_COMBAT_REACTION, "Combat opens COMBAT_REACTION window")

	# Player 0 plays Lining Patch (+3) -> player power = 1 + 3 = 4 (tie: 4 <= 4, not winning yet)
	# Let's give Player 0 a second Lining Patch or buff, OR equip Oak Buckler first. Let's play Lining Patch (+3) and another Lining Patch (+3) -> 7!
	var patch2_iid := _give_card_by_def(engine, 0, "card_lining_patch")
	var r2 := engine.submit_action({
		"actor_seat": 0,
		"action_key": "cmd_p0_patch1",
		"expected_version": engine.state.version,
		"type": "PLAY_CARD",
		"params": {"instance_id": patch_iid, "target_side": "player"}
	})
	_assert(r2.ok, "Player 0 plays first 'Подкладка' (+3)")

	# Opponent (Seat 1) reacts with Rust Powder (-2 on player) -> player power = 1 + 3 - 2 = 2
	var r3 := engine.submit_action({
		"actor_seat": 1,
		"action_key": "cmd_p1_rust",
		"expected_version": engine.state.version,
		"type": "PLAY_CARD",
		"params": {"instance_id": rust_iid, "target_side": "player"}
	})
	_assert(r3.ok, "Opponent reacts in window with 'Щепотка ржавчины' (-2)")

	# Player 0 counters with second Lining Patch (+3) -> player power = 1 + 3 - 2 + 3 = 5 > 4!
	var r4 := engine.submit_action({
		"actor_seat": 0,
		"action_key": "cmd_p0_patch2",
		"expected_version": engine.state.version,
		"type": "PLAY_CARD",
		"params": {"instance_id": patch2_iid, "target_side": "player"}
	})
	_assert(r4.ok and int(engine.compute_combat_breakdown().get("player_total", 0)) == 5, "Combat breakdown equals 5 vs 4")

	# Both seats pass reaction window -> combat resolves once
	var p0_pass := engine.submit_action({
		"actor_seat": 0,
		"action_key": "cmd_pass_0",
		"expected_version": engine.state.version,
		"type": "PASS_REACTION"
	})
	_assert(p0_pass.ok and engine.state.phase == MatchState.PHASE_COMBAT_REACTION, "Window stays open while Seat 1 has not passed")

	var p1_pass := engine.submit_action({
		"actor_seat": 1,
		"action_key": "cmd_pass_1",
		"expected_version": engine.state.version,
		"type": "PASS_REACTION"
	})
	_assert(p1_pass.ok and engine.state.phase == MatchState.PHASE_TURN_MAIN, "Combat resolves after all pending seats pass")
	_assert(int(engine.state.players[0]["level"]) == 2, "Winner received +1 level exactly once (now level 2)")
	_assert(engine.state.active_modifiers.is_empty(), "UNTIL_END_OF_COMBAT modifiers expired cleanly on combat end")


func _test_a1_duplicate_command_idempotency() -> void:
	print("\n-> A1: Duplicate network command key idempotency")
	var engine := _make_clean_engine()
	var buckler_iid := _give_card_by_def(engine, 0, "card_oak_buckler")
	var eq_res := engine.submit_action({
		"actor_seat": 0,
		"action_key": "cmd_eq",
		"expected_version": engine.state.version,
		"type": "EQUIP_CARD",
		"params": {"instance_id": buckler_iid}
	})
	var patch_iid := _give_card_by_def(engine, 0, "card_lining_patch")
	engine.submit_action({
		"actor_seat": 0,
		"action_key": "cmd_cmb",
		"expected_version": engine.state.version,
		"type": "START_TEST_COMBAT",
		"params": {"creature_card_id": "card_clockwork_beetle"}
	})
	engine.submit_action({
		"actor_seat": 0,
		"action_key": "cmd_buff",
		"expected_version": engine.state.version,
		"type": "PLAY_CARD",
		"params": {"instance_id": patch_iid, "target_side": "player"}
	})
	# Player power = 1 (lvl) + 2 (buckler) + 3 (patch) = 6 > 4
	engine.submit_action({
		"actor_seat": 0,
		"action_key": "cmd_p0",
		"expected_version": engine.state.version,
		"type": "PASS_REACTION"
	})
	var final_cmd := {
		"actor_seat": 1,
		"action_key": "cmd_final_pass_unique",
		"expected_version": engine.state.version,
		"type": "PASS_REACTION"
	}
	var first := engine.submit_action(final_cmd)
	var lvl_after_first := int(engine.state.players[0]["level"])
	var ver_after_first := engine.state.version

	# Replay exact same command packet (simulating double click / network retry)
	var second := engine.submit_action(final_cmd)
	_assert(eq_res.ok and first.ok and second.ok and bool(second.get("deduplicated", false)), "Duplicate action_key is recognized and deduplicated")
	_assert(int(engine.state.players[0]["level"]) == lvl_after_first and engine.state.version == ver_after_first, "Duplicate command never grants double level or mutates version twice")


func _test_a1_permanent_vs_temp_modifiers() -> void:
	print("\n-> A1: Permanent equipment vs temporary effect separation")
	var engine := _make_clean_engine()
	var buckler_iid := _give_card_by_def(engine, 0, "card_oak_buckler")
	engine.submit_action({
		"actor_seat": 0,
		"action_key": "eq_1",
		"expected_version": engine.state.version,
		"type": "EQUIP_CARD",
		"params": {"instance_id": buckler_iid}
	})
	_assert(engine.state.active_modifiers.size() == 1, "Equipped item adds WHILE_EQUIPPED modifier")

	var uneq := engine.submit_action({
		"actor_seat": 0,
		"action_key": "uneq_1",
		"expected_version": engine.state.version,
		"type": "UNEQUIP_SLOT",
		"params": {"slot": "hand_1"}
	})
	_assert(uneq.ok and engine.state.active_modifiers.is_empty(), "Unequipping removes WHILE_EQUIPPED modifier")


func _test_a1_private_projection_and_inspect_no_leak() -> void:
	print("\n-> A1: Per-seat private projection & card preview isolation")
	var engine := _make_clean_engine()
	var secret_iid := _give_card_by_def(engine, 0, "card_scout_candle")

	var ver_before := engine.state.version
	var inspect_res := engine.submit_action({
		"actor_seat": 0,
		"action_key": "insp_1",
		"expected_version": engine.state.version,
		"type": "INSPECT_HAND_CARD",
		"params": {"instance_id": secret_iid}
	})
	_assert(inspect_res.ok and engine.state.version == ver_before, "Inspecting own hand card does not advance public version")

	var cancel_res := engine.submit_action({
		"actor_seat": 0,
		"action_key": "cancel_prev_1",
		"expected_version": engine.state.version,
		"type": "CANCEL_PREVIEW"
	})
	_assert(cancel_res.ok and engine.state.version == ver_before, "Cancelling UI preview does not spend resources or mutate state")

	var p1_proj := engine.state.build_player_projection(1, engine.pack)
	var p1_json := JSON.stringify(p1_proj)
	_assert(not p1_json.contains(secret_iid) and not p1_json.contains("card_scout_candle"), "Opponent projection does not leak closed hand card IDs or faces")
	_assert(not p1_proj.has("tactic_draw_pile") and not p1_proj.has("rng_state"), "Projection hides draw pile order and RNG state")


func _test_a1_entrance_immutable_and_illegal_explore_no_leak() -> void:
	print("\n-> A1: Immovable Entrance & illegal tile orientation rejection")
	var engine := _make_clean_engine()
	var flip_try := engine.submit_action({
		"actor_seat": 0,
		"action_key": "flip_entrance",
		"expected_version": engine.state.version,
		"type": "MANIPULATE_TILE",
		"params": {"cell_key": "0,0"}
	})
	_assert(not flip_try.ok and str(flip_try.get("error_code", "")) == "ERROR_ENTRANCE_IMMUTABLE", "Entrance at (0,0) cannot be flipped or moved")

	# Top unrevealed tile is tile_room_01_a whose default W link is link_solid_wall.
	# Exploring East (dir="E") with rotation_deg=0 puts the new tile's W side against Entrance's E exit -> blocked!
	var tiles_before := engine.state.unrevealed_tile_stack.size()
	var move_before := int(engine.state.players[0]["move_points"])
	var bad_explore := engine.submit_action({
		"actor_seat": 0,
		"action_key": "bad_exp",
		"expected_version": engine.state.version,
		"type": "EXPLORE_AND_MOVE",
		"params": {"direction": "E", "rotation_deg": 0}
	})
	_assert(not bad_explore.ok and str(bad_explore.get("error_code", "")) == "ERROR_ILLEGAL_TILE_ORIENTATION", "Illegal tile orientation is rejected with clear reason")
	_assert(engine.state.unrevealed_tile_stack.size() == tiles_before and int(engine.state.players[0]["move_points"]) == move_before, "Rejected explore neither consumes tile stack nor spends move points")


func _test_a1_two_step_tile_reveal_rotate_and_commit() -> void:
	print("\n-> A1: Two-step tabletop exploration (Reveal Room -> Rotate -> Commit)")
	var engine := _make_clean_engine()
	# Top room is tile_room_01_a ("Тесный коридор", default W = solid_wall, N = open_arch).
	var begin_res := engine.submit_action({
		"actor_seat": 0,
		"action_key": "exp_begin_e",
		"expected_version": engine.state.version,
		"type": "BEGIN_EXPLORATION",
		"params": {"direction": "E"}
	})
	_assert(begin_res.ok and not engine.state.pending_exploration.is_empty(), "BEGIN_EXPLORATION draws and reveals the pending room tile")
	var proj := engine.state.build_player_projection(0, engine.pack)
	_assert(str(proj.get("pending_exploration", {}).get("title", "")) == "Тесный коридор", "Projection exposes exact room title, exits, and rules for rotation UI")

	# Rotation 0 puts W (solid_wall) against Entrance's E -> illegal! Pending tile stays open so player can rotate.
	var bad_commit := engine.submit_action({
		"actor_seat": 0,
		"action_key": "exp_commit_bad",
		"expected_version": engine.state.version,
		"type": "COMMIT_EXPLORATION",
		"params": {"rotation_deg": 0}
	})
	_assert(not bad_commit.ok and not engine.state.pending_exploration.is_empty(), "Illegal rotation rejected while keeping drawn tile ready for valid rotation")

	# Rotating 270 deg moves default N (open_arch) to W -> legal!
	var good_commit := engine.submit_action({
		"actor_seat": 0,
		"action_key": "exp_commit_270",
		"expected_version": engine.state.version,
		"type": "COMMIT_EXPLORATION",
		"params": {"rotation_deg": 270}
	})
	_assert(good_commit.ok and engine.state.pending_exploration.is_empty() and engine.state.board_cells.has("1,0"), "Valid 270° rotation places room tile at (1,0) and moves hero in")


func _test_a1_mid_reaction_save_restore() -> void:
	print("\n-> A1: Host snapshot save & restore mid-reaction window")
	var engine := _make_clean_engine()
	_give_card_by_def(engine, 0, "card_lining_patch")
	engine.submit_action({
		"actor_seat": 0,
		"action_key": "save_cmb_start",
		"expected_version": engine.state.version,
		"type": "START_TEST_COMBAT",
		"params": {"creature_card_id": "card_clockwork_beetle"}
	})
	var snap := engine.state.export_host_save()
	var restored_state := MatchState.from_host_save(snap)
	var restored_engine := RulesEngine.new(engine.pack, restored_state)

	_assert(restored_engine.state.phase == MatchState.PHASE_COMBAT_REACTION, "Restored match preserves open reaction window")
	_assert((restored_engine.state.players[0]["hand"] as Array).size() == 1, "Restored match preserves private hands")


func _test_prerelease_search_gold_boss_and_monster_phase() -> void:
	print("\n-> Pre-Release: Search Table, Gold->Level 9 Guard, Monster Phase & Final Boss Victory")
	# Scripted rolls: [6] for Search (roll 6 - 1 room mod = 5 -> tactic_scroll), [5] for Run Away escape, [1] for Monster Phase red arrow
	var engine := _make_clean_engine([6, 5, 1])

	# 1. Explore North into tile_room_01_a ("Тесный коридор", search_modifier = -1, red arrow = "N")
	engine.submit_action({
		"actor_seat": 0,
		"action_key": "pr_exp_n",
		"expected_version": engine.state.version,
		"type": "EXPLORE_AND_MOVE",
		"params": {"direction": "N", "rotation_deg": 0}
	})
	var srch := engine.submit_action({
		"actor_seat": 0,
		"action_key": "pr_search_1",
		"expected_version": engine.state.version,
		"type": "SEARCH_ROOM"
	})
	_assert(srch.ok and int(srch.get("details", {}).get("modified_roll", 0)) == 5, "Search table applies room modifier (6 - 1 = 5)")

	var srch_dup := engine.submit_action({
		"actor_seat": 0,
		"action_key": "pr_search_dup",
		"expected_version": engine.state.version,
		"type": "SEARCH_ROOM"
	})
	_assert(not srch_dup.ok and str(srch_dup.get("error_code", "")) == "ERROR_ALREADY_SEARCHED", "Cannot search the same room twice in one turn")

	# 2. Spawn monster & escape -> monster remains as roaming_monster in (0,-1); end turn triggers Monster Phase & Hand Charity
	engine.submit_action({
		"actor_seat": 0,
		"action_key": "pr_cmb_roam",
		"expected_version": engine.state.version,
		"type": "START_TEST_COMBAT",
		"params": {"creature_card_id": "card_clockwork_beetle"}
	})
	engine.submit_action({"actor_seat": 0, "action_key": "pr_pass0", "expected_version": engine.state.version, "type": "PASS_REACTION"})
	engine.submit_action({"actor_seat": 1, "action_key": "pr_pass1", "expected_version": engine.state.version, "type": "PASS_REACTION"})
	_assert(engine.state.roaming_monsters.size() == 1, "Escaped combat leaves persistent roaming monster figure in room")

	var end_res := engine.submit_action({"actor_seat": 0, "action_key": "pr_end0", "expected_version": engine.state.version, "type": "END_TURN"})
	_assert(end_res.ok and engine.state.active_seat == 1, "Turn ends cleanly after Monster Phase and Hand Limit check")
	var mob_rec: Dictionary = engine.state.roaming_monsters.values()[0]
	_assert(str(mob_rec.get("cell_key", "")) != "0,0", "Monster Phase never allows monster to stop permanently on Entrance (0,0)")

	# 3. Gold -> Level guard: can buy up to Level 9, strictly rejected for Level 10!
	engine.state.players[1]["level"] = 8
	engine.state.players[1]["gold"] = 2000
	var buy_9 := engine.submit_action({
		"actor_seat": 1,
		"action_key": "pr_buy_lvl9",
		"expected_version": engine.state.version,
		"type": "SELL_ITEMS_FOR_LEVEL",
		"params": {"instance_ids": []}
	})
	_assert(buy_9.ok and int(engine.state.players[1]["level"]) == 9 and int(engine.state.players[1]["gold"]) == 1000, "Gold buys up to Level 9 and stops before Level 10")

	var buy_10 := engine.submit_action({
		"actor_seat": 1,
		"action_key": "pr_buy_lvl10_illegal",
		"expected_version": engine.state.version,
		"type": "SELL_ITEMS_FOR_LEVEL",
		"params": {"instance_ids": []}
	})
	_assert(not buy_10.ok and str(buy_10.get("error_code", "")) == "ERROR_CANNOT_BUY_LEVEL_10", "Buying Level 10 with gold is strictly forbidden")

	# 4. Final Boss Challenge at Entrance on Level 10 -> Match Victory!
	engine.state.players[1]["level"] = 10
	engine.state.players[1]["cell_key"] = "0,0"
	var p1_patch1 := _give_card_by_def(engine, 1, "card_lining_patch")
	var p1_buckler := _give_card_by_def(engine, 1, "card_oak_buckler")
	engine.submit_action({"actor_seat": 1, "action_key": "pr_eq_b", "expected_version": engine.state.version, "type": "EQUIP_CARD", "params": {"instance_id": p1_buckler}})
	var boss_start := engine.submit_action({"actor_seat": 1, "action_key": "pr_boss_go", "expected_version": engine.state.version, "type": "CHALLENGE_BOSS"})
	_assert(boss_start.ok and bool(engine.state.active_combat.get("is_boss", false)), "Level 10 hero at Entrance challenges the Final Boss (power 12)")

	# Level 10 + Buckler (+2) + Lining Patch (+3) = 15 > 12!
	engine.submit_action({"actor_seat": 1, "action_key": "pr_boss_buff", "expected_version": engine.state.version, "type": "PLAY_CARD", "params": {"instance_id": p1_patch1, "target_side": "player"}})
	engine.submit_action({"actor_seat": 0, "action_key": "pr_boss_p0", "expected_version": engine.state.version, "type": "PASS_REACTION"})
	engine.submit_action({"actor_seat": 1, "action_key": "pr_boss_p1", "expected_version": engine.state.version, "type": "PASS_REACTION"})
	_assert(engine.state.phase == MatchState.PHASE_FINISHED and str(engine.state.match_result.get("outcome", "")) == "SOLO_VICTORY", "Defeating Final Boss at Entrance on Level 10 finishes match with SOLO_VICTORY")
