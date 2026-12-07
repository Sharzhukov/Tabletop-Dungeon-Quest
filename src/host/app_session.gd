extends Node

signal screen_changed(screen_name: String)
signal lobby_updated()
signal match_projection_updated(projection: Dictionary)
signal status_toast(message: String, is_error: bool)
signal settings_changed(settings: Dictionary)

const SCREEN_MAIN_MENU: String = "MAIN_MENU"
const SCREEN_HUB: String = "HUB"
const SCREEN_LOBBY: String = "LOBBY"
const SCREEN_TABLE: String = "TABLE"
const SCREEN_SUMMARY: String = "SUMMARY"
const SCREEN_HELP: String = "HELP"
const SCREEN_SETTINGS: String = "SETTINGS"

const SAVE_PATH: String = "user://host_last_match_save.json"
const PROFILE_PATH: String = "user://guest_profile.json"
const SETTINGS_PATH: String = "user://user_settings.json"
const DEFAULT_MANIFEST: String = "res://data/packs/test_pack/manifest.json"

const COLOR_PRESETS: Array[Dictionary] = [
	{"id": "amber", "label": "Янтарный рыцарь", "marker": "A", "hex": "#e09f3e"},
	{"id": "cobalt", "label": "Кобальтовый маг", "marker": "B", "hex": "#4a8fe7"},
	{"id": "emerald", "label": "Изумрудный следопыт", "marker": "C", "hex": "#44b77b"},
	{"id": "crimson", "label": "Гранатовый клирик", "marker": "D", "hex": "#d9534f"},
	{"id": "violet", "label": "Аметистовый бард", "marker": "E", "hex": "#9b6bcc"},
	{"id": "slate", "label": "Стальной страж", "marker": "F", "hex": "#8395a7"}
]

const RESOLUTION_PRESETS: Array[Vector2i] = [
	Vector2i(1280, 720),
	Vector2i(1440, 900),
	Vector2i(1600, 900),
	Vector2i(1920, 1080),
	Vector2i(2560, 1440)
]

var current_screen: String = SCREEN_MAIN_MENU
var previous_screen: String = SCREEN_MAIN_MENU

var guest_profile: Dictionary = {
	"display_name": "Искатель",
	"avatar_id": "lantern",
	"preferred_color": "amber",
	"last_vps_host": "127.0.0.1",
	"last_vps_port": 24770
}

var user_settings: Dictionary = {
	"window_mode": 0,
	"resolution_index": 1,
	"ui_scale": 1.0,
	"msaa_level": 2,
	"shadows_enabled": true,
	"reduced_animations": false,
	"camera_speed": 1.0,
	"invert_orbit": false,
	"master_volume": 0.85,
	"music_volume": 0.40,
	"ui_volume": 0.85,
	"sfx_volume": 0.85
}

var audio_fx: AudioFx = null
var net_transport: NetTransport = null
var content_pack: ContentPack = null
var pack_load_errors: Array[String] = []

var lobby_state: Dictionary = {}
var engine: RulesEngine = null
var remote_cached_projection: Dictionary = {}
var active_local_viewer_seat: int = 0
var _cmd_seq: int = 1
var last_rejection_reason: String = ""


func _ready() -> void:
	audio_fx = AudioFx.new()
	add_child(audio_fx)

	net_transport = NetTransport.new()
	add_child(net_transport)

	_load_profile()
	_load_settings()
	apply_settings(user_settings, false)

	var res := ContentPack.load_from_manifest(DEFAULT_MANIFEST)
	if res.ok:
		content_pack = res.pack
	else:
		pack_load_errors.assign(res.errors)
		push_error("ContentPack load errors: " + "; ".join(pack_load_errors))

	_check_cli_dedicated_server_args()


func _check_cli_dedicated_server_args() -> void:
	var all_args := OS.get_cmdline_args()
	all_args.append_array(OS.get_cmdline_user_args())
	var run_server := false
	var port := NetTransport.DEFAULT_PORT
	var room_code := OS.get_environment("TDQ_ROOM_CODE").strip_edges().to_upper()
	var resume_save := false

	for i in range(all_args.size()):
		var arg := str(all_args[i])
		if arg == "--server" or arg == "--dedicated-server":
			run_server = true
		elif arg.begins_with("--port="):
			port = int(arg.trim_prefix("--port="))
		elif arg == "--port" and i + 1 < all_args.size():
			port = int(all_args[i + 1])
		elif arg.begins_with("--room-code="):
			room_code = arg.trim_prefix("--room-code=").to_upper()
		elif arg == "--room-code" and i + 1 < all_args.size():
			room_code = str(all_args[i + 1]).to_upper()
		elif arg == "--resume":
			resume_save = true

	if not run_server:
		return

	if room_code.length() < 20 or room_code.length() > 128:
		printerr("[VPS Dedicated Server] Set TDQ_ROOM_CODE to a randomly generated room code (20–128 characters).")
		get_tree().quit(1)
		return
	var start_res := net_transport.start_server(port, true, room_code)
	if not bool(start_res.get("ok", false)):
		printerr("[VPS Dedicated Server] Failed to bind port %d: %s" % [port, str(start_res.get("reason", ""))])
		get_tree().quit(1)
		return

	if resume_save and has_saved_match():
		var raw := FileAccess.get_file_as_string(SAVE_PATH).strip_edges()
		var parsed = JSON.parse_string(raw)
		if typeof(parsed) == TYPE_DICTIONARY:
			engine = RulesEngine.new(content_pack, MatchState.from_host_save(parsed))
			print("[VPS Dedicated Server] Resumed saved match %s (v%d)" % [engine.state.match_id, engine.state.version])

	print("==========================================================")
	print(" Tabletop Dungeon Quest — VPS Dedicated Server Ready")
	print(" UDP Port   : %d" % int(start_res.get("port", port)))

	print(" Pack       : %s (%s)" % [
		str(content_pack.manifest.get("pack_id", "")),
		str(content_pack.manifest.get("pack_version", ""))
	])
	print("==========================================================")


func is_online_session() -> bool:
	return net_transport != null and net_transport.is_network_active()


func navigate_to(screen_name: String) -> void:
	if audio_fx != null:
		audio_fx.play_ui("ui_click")
	if screen_name != SCREEN_HELP and screen_name != SCREEN_SETTINGS:
		previous_screen = current_screen
	elif current_screen != SCREEN_HELP and current_screen != SCREEN_SETTINGS:
		previous_screen = current_screen
	current_screen = screen_name
	screen_changed.emit(current_screen)


func return_to_previous_screen() -> void:
	if audio_fx != null:
		audio_fx.play_ui("ui_click")
	current_screen = previous_screen
	screen_changed.emit(current_screen)


func apply_settings(updated: Dictionary, persist: bool = true) -> void:
	for k in updated.keys():
		user_settings[k] = updated[k]

	if DisplayServer.get_name() != "headless":
		var mode := int(user_settings.get("window_mode", 0))
		match mode:
			0:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
				var r_idx := clampi(int(user_settings.get("resolution_index", 1)), 0, RESOLUTION_PRESETS.size() - 1)
				var target_size := RESOLUTION_PRESETS[r_idx]
				DisplayServer.window_set_size(target_size)
			1:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MAXIMIZED)
			2:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)

		var scale_val := clampf(float(user_settings.get("ui_scale", 1.0)), 0.85, 1.30)
		get_tree().root.content_scale_factor = scale_val

		var msaa_idx := clampi(int(user_settings.get("msaa_level", 2)), 0, 2)
		var vp_msaa := Viewport.MSAA_DISABLED
		if msaa_idx == 1:
			vp_msaa = Viewport.MSAA_2X
		elif msaa_idx == 2:
			vp_msaa = Viewport.MSAA_4X
		get_viewport().msaa_3d = vp_msaa

	if audio_fx != null:
		audio_fx.apply_volumes(
			float(user_settings.get("master_volume", 0.85)),
			float(user_settings.get("music_volume", 0.40)),
			float(user_settings.get("ui_volume", 0.85)),
			float(user_settings.get("sfx_volume", 0.85))
		)

	if persist:
		var f := FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(user_settings, "\t"))

	settings_changed.emit(user_settings)


func save_profile(updated: Dictionary) -> void:
	for k in updated.keys():
		guest_profile[k] = updated[k]
	var f := FileAccess.open(PROFILE_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(guest_profile, "\t"))


func has_saved_match() -> bool:
	if not FileAccess.file_exists(SAVE_PATH):
		return false
	var raw := FileAccess.get_file_as_string(SAVE_PATH).strip_edges()
	return not raw.is_empty()


func get_saved_match_meta() -> Dictionary:
	if not has_saved_match():
		return {}
	var raw := FileAccess.get_file_as_string(SAVE_PATH).strip_edges()
	if raw.is_empty():
		return {}
	var parsed = JSON.parse_string(raw)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	return {
		"match_id": str(parsed.get("match_id", "")),
		"pack_id": str(parsed.get("pack_id", "")),
		"pack_version": str(parsed.get("pack_version", "")),
		"version": int(parsed.get("version", 1)),
		"phase": str(parsed.get("phase", "")),
		"saved_at": str(parsed.get("saved_at", ""))
	}


func resume_saved_match() -> bool:
	if content_pack == null or not has_saved_match():
		_emit_toast("Нет доступного сохранения или не загружен пакет данных.", true)
		return false
	var raw := FileAccess.get_file_as_string(SAVE_PATH).strip_edges()
	if raw.is_empty():
		_emit_toast("Файл сохранения пуст.", true)
		return false
	var parsed = JSON.parse_string(raw)
	if typeof(parsed) != TYPE_DICTIONARY:
		_emit_toast("Снимок сохранения повреждён и не был загружен.", true)
		return false
	if str(parsed.get("pack_id", "")) != str(content_pack.manifest.get("pack_id", "")):
		_emit_toast("Несовместимый пакет контента в сохранении.", true)
		return false
	if net_transport != null:
		net_transport.stop_network()
	var st := MatchState.from_host_save(parsed)
	engine = RulesEngine.new(content_pack, st)
	active_local_viewer_seat = st.active_seat
	navigate_to(SCREEN_TABLE)
	_broadcast_local_projection()
	_emit_toast("Сохранённый стол восстановлен (снимок v%d)." % st.version, false)
	return true


func start_quick_demo_match() -> void:
	if net_transport != null:
		net_transport.stop_network()
	create_lobby()
	lobby_state["seats"][0]["ready"] = true
	start_match_from_lobby()


func create_lobby() -> void:
	if net_transport != null:
		net_transport.stop_network()
	engine = null
	var code := "TDQ-%04d" % (randi() % 9000 + 1000)
	lobby_state = {
		"room_code": code,
		"host_seat": 0,
		"rules_mode": "test_sandbox",
		"network_mode": "offline",
		"pack_id": str(content_pack.manifest.get("pack_id", "tdq_test_base")) if content_pack else "missing",
		"pack_version": str(content_pack.manifest.get("pack_version", "0.2.0-prerelease")) if content_pack else "0.0.0",
		"turn_timer_enabled": false,
		"chat": ["Локальная комната %s создана (режим на одном ПК)." % code],
		"seats": [
			{
				"seat": 0,
				"name": str(guest_profile.get("display_name", "Искатель")),
				"color_id": str(guest_profile.get("preferred_color", "amber")),
				"marker": "A",
				"ready": false,
				"is_host": true,
				"is_local_partner": false
			},
			{
				"seat": 1,
				"name": "Напарник Борис",
				"color_id": "cobalt",
				"marker": "B",
				"ready": true,
				"is_host": false,
				"is_local_partner": true
			}
		]
	}
	navigate_to(SCREEN_LOBBY)
	lobby_updated.emit()


func host_online_lobby(port: int, room_code_override: String = "") -> void:
	engine = null
	var res := net_transport.start_server(port, false, room_code_override)
	if not bool(res.get("ok", false)):
		_emit_toast(str(res.get("reason", "Ошибка запуска UDP хоста.")), true)
		return
	save_profile({"last_vps_port": port})
	navigate_to(SCREEN_LOBBY)
	_emit_toast("Онлайн-сервер запущен на UDP порту %d • Код: %s" % [port, str(res.get("room_code", ""))], false)


func connect_online_vps(host_ip: String, port: int, room_code: String) -> void:
	engine = null
	save_profile({"last_vps_host": host_ip.strip_edges(), "last_vps_port": port})
	var res := net_transport.connect_to_vps(host_ip, port, room_code)
	if not bool(res.get("ok", false)):
		_emit_toast(str(res.get("reason", "Ошибка подключения.")), true)
		return
	_emit_toast("Подключение к VPS %s:%d/UDP..." % [host_ip.strip_edges(), port], false)


func leave_current_lobby() -> void:
	if net_transport != null and net_transport.is_network_active():
		net_transport.stop_network()
	navigate_to(SCREEN_HUB)


func add_lobby_test_seat() -> void:
	if is_online_session():
		_emit_toast("В онлайн-комнате места занимают реальные игроки при подключении по UDP-порту и коду.", true)
		return
	var seats: Array = lobby_state.get("seats", [])
	var max_seats := int(content_pack.manifest.get("supported_seats_max", 4)) if content_pack else 4
	if seats.size() >= max_seats:
		_emit_toast("В базовом наборе максимум %d места (слоты 5–6 зарезервированы под расширение)." % max_seats, true)
		return
	var idx := seats.size()
	var preset: Dictionary = COLOR_PRESETS[idx % COLOR_PRESETS.size()]
	seats.append({
		"seat": idx,
		"name": "Искатель %d" % (idx + 1),
		"color_id": preset.id,
		"marker": preset.marker,
		"ready": true,
		"is_host": false,
		"is_local_partner": true
	})
	_reset_all_ready_on_settings_change("Состав комнаты изменён — подтвердите готовность.")
	lobby_updated.emit()


func remove_last_lobby_seat() -> void:
	if is_online_session():
		_emit_toast("В онлайн-режиме места привязаны к токенам подключённых участников.", true)
		return
	var seats: Array = lobby_state.get("seats", [])
	if seats.size() <= 2:
		_emit_toast("Для партии нужно минимум 2 участника.", true)
		return
	seats.pop_back()
	_reset_all_ready_on_settings_change("Место удалено.")
	lobby_updated.emit()


func set_lobby_rules_mode(new_mode: String) -> void:
	if net_transport != null and net_transport.is_remote_client():
		_emit_toast("Менять режим правил может только ведущий комнаты.", true)
		return
	if str(lobby_state.get("rules_mode", "")) == new_mode:
		return
	lobby_state["rules_mode"] = new_mode
	_reset_all_ready_on_settings_change("Изменён режим правил — готовность сброшена.")
	if is_online_session():
		net_transport.broadcast_lobby_from_server()
	lobby_updated.emit()


func toggle_host_ready() -> void:
	if audio_fx != null:
		audio_fx.play_ui("ui_click")
	if net_transport != null and net_transport.is_remote_client():
		net_transport.send_client_lobby_ready_toggle()
		return
	if is_online_session() and net_transport.mode == "listen_host":
		var tok := net_transport.local_player_token
		if net_transport._token_registry.has(tok):
			net_transport._token_registry[tok]["ready"] = not bool(net_transport._token_registry[tok]["ready"])
			net_transport._rebuild_lobby_seats_from_registry()
			net_transport.broadcast_lobby_from_server()
			lobby_updated.emit()
		return
	var seats: Array = lobby_state.get("seats", [])
	if seats.is_empty():
		return
	seats[0]["ready"] = not bool(seats[0].get("ready", false))
	lobby_updated.emit()


func regenerate_lobby_code() -> void:
	if net_transport != null and net_transport.is_remote_client():
		_emit_toast("Перевыпустить код приглашения может только ведущий.", true)
		return
	if audio_fx != null:
		audio_fx.play_ui("ui_click")
	var code := NetTransport.generate_room_code()
	lobby_state["room_code"] = code
	net_transport.append_lobby_message("Код приглашения перевыпущен.")
	if is_online_session():
		net_transport.broadcast_lobby_from_server()
	lobby_updated.emit()


func post_lobby_chat(msg: String) -> void:
	var text := msg.strip_edges()
	if text.is_empty():
		return
	if audio_fx != null:
		audio_fx.play_ui("ui_click")
	if net_transport != null and net_transport.is_remote_client():
		net_transport.send_client_lobby_chat(text)
		return
	net_transport.append_lobby_message("%s: %s" % [str(guest_profile.get("display_name", "Искатель")), text.left(240)])
	if is_online_session():
		net_transport.broadcast_lobby_from_server()
	lobby_updated.emit()


func start_match_from_lobby() -> void:
	if net_transport != null and net_transport.is_remote_client():
		net_transport.send_client_start_request()
		return
	if content_pack == null:
		_emit_toast("Пакет контента не загружен.", true)
		return
	var seats: Array = lobby_state.get("seats", [])
	if seats.size() < 2:
		_emit_toast("Для начала партии требуется минимум 2 участника в лобби.", true)
		return
	for s in seats:
		if not bool(s.get("ready", false)):
			_emit_toast("Не все участники подтвердили готовность.", true)
			return

	var res := RulesEngine.create_match(content_pack, {
		"rules_mode": str(lobby_state.get("rules_mode", "test_sandbox")),
		"seats": seats,
		"seed": randi()
	})
	if not res.ok:
		last_rejection_reason = str(res.error)
		_emit_toast(last_rejection_reason, true)
		return

	engine = res.engine
	active_local_viewer_seat = 0 if is_online_session() else engine.state.active_seat
	_write_host_checkpoint()
	if audio_fx != null:
		audio_fx.play_sfx("turn_bell")

	if is_online_session():
		for pid in net_transport._peer_sessions.keys():
			if int(pid) == 1:
				continue
			var p_seat := int(net_transport._peer_sessions[pid]["seat"])
			var proj := engine.state.build_player_projection(p_seat, content_pack)
			net_transport._rpc_enter_table.rpc_id(int(pid), proj)

	navigate_to(SCREEN_TABLE)
	_broadcast_local_projection()


func set_local_viewer_seat(seat_idx: int) -> void:
	if is_online_session():
		if seat_idx != active_local_viewer_seat:
			_emit_toast("В онлайн-режиме чужие руки закрыты — вы видите только собственную проекцию.", true)
		return
	if engine == null or not engine.state.players.has(seat_idx):
		return
	if audio_fx != null:
		audio_fx.play_ui("ui_click")
	active_local_viewer_seat = seat_idx
	_broadcast_local_projection()


func dispatch_player_command(action_type: String, params: Dictionary = {}, actor_override: int = -1) -> Dictionary:
	var action_key := "ui_%d_%d" % [Time.get_ticks_msec(), _cmd_seq]
	_cmd_seq += 1

	if net_transport != null and net_transport.is_remote_client():
		var expected_v := int(remote_cached_projection.get("version", 1))
		net_transport.send_client_match_command(action_type, params, action_key, expected_v)
		return {"ok": true, "queued_remote": true}

	if engine == null:
		return {"ok": false, "reason": "Матч не запущен."}
	var actor := active_local_viewer_seat if actor_override < 0 else actor_override
	var cmd := {
		"actor_seat": actor,
		"action_key": action_key,
		"expected_version": engine.state.version,
		"type": action_type,
		"params": params
	}

	var res := engine.submit_action(cmd)
	if not bool(res.get("ok", false)):
		last_rejection_reason = str(res.get("reason", "Действие отклонено ядром правил."))
		_emit_toast(last_rejection_reason, true)
		return res

	last_rejection_reason = ""
	_play_action_sfx(action_type, res)

	if action_type == "END_TURN" and not is_online_session():
		active_local_viewer_seat = engine.state.active_seat

	_write_host_checkpoint()
	if is_online_session():
		net_transport.broadcast_projections_from_server()
	if engine.state.phase == MatchState.PHASE_FINISHED:
		navigate_to(SCREEN_SUMMARY)
	elif not is_online_session():
		_broadcast_local_projection()

	if not bool(res.get("preview_cancelled", false)) and action_type != "INSPECT_HAND_CARD":
		_emit_toast(str(res.get("summary", "Выполнено.")), false)
	return res


func get_current_projection() -> Dictionary:
	if net_transport != null and net_transport.is_remote_client():
		return remote_cached_projection
	if engine == null or content_pack == null:
		return {}
	return engine.state.build_player_projection(active_local_viewer_seat, content_pack)


func _play_action_sfx(action_type: String, res: Dictionary) -> void:
	if audio_fx == null:
		return
	match action_type:
		"EXPLORE_AND_MOVE", "COMMIT_EXPLORATION":
			audio_fx.play_sfx("tile_place")
		"BEGIN_EXPLORATION", "SEARCH_ROOM", "SELL_ITEMS_FOR_LEVEL":
			audio_fx.play_sfx("card_pick")
		"MOVE_STEP":
			audio_fx.play_sfx("step")
		"START_TEST_COMBAT", "CHALLENGE_BOSS":
			audio_fx.play_sfx("combat_start")
		"PLAY_CARD", "EQUIP_CARD", "UNEQUIP_SLOT":
			audio_fx.play_sfx("card_pick")
		"PASS_REACTION":
			var details: Dictionary = res.get("details", {})
			if details.has("won"):
				audio_fx.play_sfx("victory" if bool(details.get("won", false)) else "error")
			else:
				audio_fx.play_ui("ui_click")
		"END_TURN":
			audio_fx.play_sfx("turn_bell")


func _emit_toast(msg: String, is_err: bool) -> void:
	if audio_fx != null and is_err:
		audio_fx.play_sfx("error")
	status_toast.emit(msg, is_err)


func _broadcast_local_projection() -> void:
	if engine == null or content_pack == null:
		return
	match_projection_updated.emit(get_current_projection())


func _write_host_checkpoint() -> void:
	if engine == null:
		return
	var snap := engine.state.export_host_save()
	snap["saved_at"] = Time.get_datetime_string_from_system(false, true)
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(snap, "\t"))


func _reset_all_ready_on_settings_change(chat_notice: String) -> void:
	for s in lobby_state.get("seats", []):
		if is_online_session():
			s["ready"] = false
		elif bool(s.get("is_host", false)):
			s["ready"] = false
	if is_online_session():
		for tok in net_transport._token_registry.keys():
			net_transport._token_registry[tok]["ready"] = false
	(lobby_state["chat"] as Array).append(chat_notice)


func _load_profile() -> void:
	if not FileAccess.file_exists(PROFILE_PATH):
		return
	var raw := FileAccess.get_file_as_string(PROFILE_PATH).strip_edges()
	if raw.is_empty():
		return
	var parsed = JSON.parse_string(raw)
	if typeof(parsed) == TYPE_DICTIONARY:
		for k in parsed.keys():
			guest_profile[k] = parsed[k]


func _load_settings() -> void:
	if not FileAccess.file_exists(SETTINGS_PATH):
		return
	var raw := FileAccess.get_file_as_string(SETTINGS_PATH).strip_edges()
	if raw.is_empty():
		return
	var parsed = JSON.parse_string(raw)
	if typeof(parsed) == TYPE_DICTIONARY:
		for k in parsed.keys():
			user_settings[k] = parsed[k]
