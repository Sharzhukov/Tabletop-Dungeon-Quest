class_name NetTransport
extends Node

signal transport_log(msg: String)
signal connection_failed_with_reason(reason: String)

const PROTOCOL_VERSION: String = "tdq_net_v2"
const DEFAULT_PORT: int = 24770
const MAX_PEERS: int = 8
const MAX_CHAT_LINES: int = 80
const MAX_RPC_PER_SECOND: int = 20
const HANDSHAKE_TIMEOUT_SECONDS: float = 5.0

# Active mode: "offline" | "dedicated_server" | "listen_host" | "client"
var mode: String = "offline"
var bind_port: int = DEFAULT_PORT
var server_address: String = "127.0.0.1"
var local_player_token: String = ""

# Authoritative server-side maps (never sent to clients!)
# peer_id (int) -> {player_token, seat, display_name}
var _peer_sessions: Dictionary = {}
# player_token (String) -> {seat, display_name, color_id, marker, ready, connected_peer_id}
var _token_registry: Dictionary = {}
var _pending_peers: Dictionary = {}
var _rpc_windows: Dictionary = {}


func _ready() -> void:
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	_ensure_local_player_token()


func is_network_active() -> bool:
	return mode != "offline" and multiplayer.multiplayer_peer != null


func is_authoritative() -> bool:
	return mode == "offline" or mode == "dedicated_server" or mode == "listen_host"


func is_remote_client() -> bool:
	return mode == "client"


func start_server(port: int = DEFAULT_PORT, is_dedicated: bool = false, room_code_override: String = "") -> Dictionary:
	var code := room_code_override.strip_edges().to_upper()
	if code.is_empty():
		code = generate_room_code()
	if code.length() < 20 or code.length() > 128:
		return {"ok": false, "reason": "Код комнаты должен содержать от 20 до 128 символов."}
	stop_network()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, MAX_PEERS)
	if err != OK:
		var reason := "Не удалось открыть UDP порт %d (код ошибки Godot %d). Проверьте, не занят ли порт." % [port, err]
		connection_failed_with_reason.emit(reason)
		return {"ok": false, "reason": reason}

	multiplayer.multiplayer_peer = peer
	bind_port = port
	mode = "dedicated_server" if is_dedicated else "listen_host"
	_peer_sessions.clear()
	_token_registry.clear()

	AppSession.lobby_state = {
		"room_code": code,
		"host_seat": 0,
		"rules_mode": "test_sandbox",
		"pack_id": str(AppSession.content_pack.manifest.get("pack_id", "tdq_test_base")),
		"pack_version": str(AppSession.content_pack.manifest.get("pack_version", "0.2.0-prerelease")),
		"turn_timer_enabled": false,
		"network_mode": mode,
		"port": port,
		"chat": ["Авторитетный сервер запущен на UDP порту %d • Код стола: %s" % [port, code]],
		"seats": []
	}

	if not is_dedicated:
		# Register local listen-host player on seat 0
		_register_or_reconnect_participant(
			1,
			local_player_token,
			str(AppSession.guest_profile.get("display_name", "Ведущий")),
			str(AppSession.guest_profile.get("preferred_color", "amber"))
		)

	var msg := "Сервер (%s) слушает 0.0.0.0:%d/UDP" % [mode, port]
	print("[NetTransport] " + msg)
	transport_log.emit(msg)
	AppSession.lobby_updated.emit()
	return {"ok": true, "port": port, "room_code": code}


func connect_to_vps(host_ip: String, port: int, room_code: String) -> Dictionary:
	stop_network()
	var clean_host := host_ip.strip_edges()
	var clean_code := room_code.strip_edges().to_upper()
	if clean_host.is_empty():
		return {"ok": false, "reason": "Укажите IP-адрес или домен VPS сервера."}
	if port < 1024 or port > 65535:
		return {"ok": false, "reason": "Укажите корректный UDP порт (1024–65535)."}
	if clean_code.is_empty():
		return {"ok": false, "reason": "Введите код закрытой комнаты."}

	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(clean_host, port)
	if err != OK:
		var reason := "Ошибка инициализации ENet клиента (%s:%d, err=%d)." % [clean_host, port, err]
		connection_failed_with_reason.emit(reason)
		return {"ok": false, "reason": reason}

	multiplayer.multiplayer_peer = peer
	server_address = clean_host
	bind_port = port
	mode = "client"
	set_meta("pending_room_code", clean_code)

	var msg := "Подключение к %s:%d/UDP..." % [clean_host, port]
	transport_log.emit(msg)
	return {"ok": true}


func stop_network() -> void:
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	_peer_sessions.clear()
	_token_registry.clear()
	_pending_peers.clear()
	_rpc_windows.clear()
	mode = "offline"


func send_client_lobby_ready_toggle() -> void:
	if is_remote_client():
		_rpc_client_toggle_ready.rpc_id(1)


func send_client_lobby_chat(message: String) -> void:
	if is_remote_client():
		_rpc_client_lobby_chat.rpc_id(1, message.left(240))


func send_client_start_request() -> void:
	if is_remote_client():
		_rpc_client_request_start.rpc_id(1)


func send_client_match_command(action_type: String, params: Dictionary, action_key: String, expected_version: int) -> void:
	if is_remote_client():
		_rpc_submit_match_command.rpc_id(1, {
			"action_key": action_key,
			"expected_version": expected_version,
			"type": action_type,
			"params": params
		})


func broadcast_lobby_from_server() -> void:
	if not is_authoritative() or mode == "offline":
		return
	var public_lobby := AppSession.lobby_state.duplicate(true)
	public_lobby.erase("room_code")
	for peer_id: int in _peer_sessions:
		if peer_id != 1:
			_rpc_receive_lobby_state.rpc_id(peer_id, public_lobby)


func broadcast_projections_from_server() -> void:
	if not is_authoritative() or mode == "offline" or AppSession.engine == null:
		return
	for peer_id in _peer_sessions.keys():
		var pid := int(peer_id)
		var seat := int(_peer_sessions[pid].get("seat", -1))
		if seat < 0:
			continue
		var personal_proj := AppSession.engine.state.build_player_projection(seat, AppSession.content_pack)
		if pid == 1:
			AppSession.active_local_viewer_seat = seat
			AppSession.match_projection_updated.emit(personal_proj)
		else:
			_rpc_receive_match_projection.rpc_id(pid, personal_proj)


func _on_connected_to_server() -> void:
	var code := str(get_meta("pending_room_code", ""))
	var payload := {
		"protocol_version": PROTOCOL_VERSION,
		"pack_id": str(AppSession.content_pack.manifest.get("pack_id", "")),
		"pack_version": str(AppSession.content_pack.manifest.get("pack_version", "")),
		"room_code": code,
		"player_token": local_player_token,
		"display_name": str(AppSession.guest_profile.get("display_name", "Искатель")),
		"preferred_color": str(AppSession.guest_profile.get("preferred_color", "cobalt"))
	}
	_rpc_client_hello.rpc_id(1, payload)


func _on_connection_failed() -> void:
	stop_network()
	var msg := "Не удалось подключиться к серверу %s:%d/UDP. Проверьте IP, открыт ли UDP-порт в фаерволе VPS и запущен ли сервер." % [server_address, bind_port]
	connection_failed_with_reason.emit(msg)
	AppSession.status_toast.emit(msg, true)


func _on_server_disconnected() -> void:
	stop_network()
	AppSession.navigate_to(AppSession.SCREEN_HUB)
	AppSession.status_toast.emit("Соединение с сервером прервано. Вы можете переподключиться по тому же коду — ваша рука сохранена на сервере.", true)


func _on_peer_connected(peer_id: int) -> void:
	if not is_authoritative() or mode == "offline":
		return
	var deadline := get_tree().create_timer(HANDSHAKE_TIMEOUT_SECONDS)
	_pending_peers[peer_id] = deadline
	deadline.timeout.connect(func():
		if _pending_peers.get(peer_id) == deadline:
			_pending_peers.erase(peer_id)
			multiplayer.multiplayer_peer.disconnect_peer(peer_id)
	)


func _on_peer_disconnected(peer_id: int) -> void:
	_pending_peers.erase(peer_id)
	_rpc_windows.erase(peer_id)
	if not is_authoritative() or not _peer_sessions.has(peer_id):
		return
	var sess: Dictionary = _peer_sessions[peer_id]
	var tok := str(sess.get("player_token", ""))
	var dname := str(sess.get("display_name", "Участник"))
	_peer_sessions.erase(peer_id)
	if _token_registry.has(tok):
		_token_registry[tok]["connected_peer_id"] = -1

	if AppSession.engine != null:
		AppSession.engine._append_journal(-1, "PUBLIC", "Участник %s временно отключился (место и карты сохранены за ним)." % dname, "")
		AppSession._write_host_checkpoint()
		broadcast_projections_from_server()
	elif not AppSession.lobby_state.is_empty():
		append_lobby_message("%s отключился." % dname)
		_rebuild_lobby_seats_from_registry()
		broadcast_lobby_from_server()
		AppSession.lobby_updated.emit()


@rpc("any_peer", "reliable")
func _rpc_client_hello(payload: Dictionary) -> void:
	if not is_authoritative():
		return
	var sender_id := multiplayer.get_remote_sender_id()

	if not _pending_peers.has(sender_id) or not _allow_rpc(sender_id):
		return
	for field in ["protocol_version", "pack_id", "pack_version", "room_code", "player_token", "display_name", "preferred_color"]:
		var value: Variant = payload.get(field)
		if typeof(value) != TYPE_STRING or value.length() > 128:
			_rpc_server_reject.rpc_id(sender_id, "Некорректный запрос подключения.")
			return

	if str(payload.get("protocol_version", "")) != PROTOCOL_VERSION:
		_rpc_server_reject.rpc_id(sender_id, "Несовместимая версия сетевого протокола.")
		return
	var expected_pack := str(AppSession.content_pack.manifest.get("pack_id", ""))
	var expected_ver := str(AppSession.content_pack.manifest.get("pack_version", ""))
	if str(payload.get("pack_id", "")) != expected_pack or str(payload.get("pack_version", "")) != expected_ver:
		_rpc_server_reject.rpc_id(sender_id, "Несовместимая версия пакета карт (сервер: %s %s)." % [expected_pack, expected_ver])
		return
	var expected_code := str(AppSession.lobby_state.get("room_code", "")).to_upper()
	if str(payload.get("room_code", "")).to_upper() != expected_code:
		_rpc_server_reject.rpc_id(sender_id, "Неверный код комнаты приглашения.")
		return

	var tok := str(payload.get("player_token", "")).strip_edges()
	if tok.length() < 32:
		_rpc_server_reject.rpc_id(sender_id, "Отсутствует токен сессии игрока.")
		return

	var display_name := str(payload.get("display_name", "Гость")).strip_edges().left(28)
	var reg_res := _register_or_reconnect_participant(
		sender_id,
		tok,
		display_name,
		str(payload.get("preferred_color", "cobalt"))
	)
	if not bool(reg_res.get("ok", false)):
		_rpc_server_reject.rpc_id(sender_id, str(reg_res.get("reason", "Стол заполнен.")))
		return

	_pending_peers.erase(sender_id)
	var assigned_seat := int(reg_res.get("seat", 0))
	if AppSession.engine != null:
		# Reconnect straight into live match with private hand intact!
		AppSession.engine._append_journal(-1, "PUBLIC", "%s переподключился за своё место [%d]." % [display_name, assigned_seat + 1], "")
		var proj := AppSession.engine.state.build_player_projection(assigned_seat, AppSession.content_pack)
		_rpc_enter_table.rpc_id(sender_id, proj)
		broadcast_projections_from_server()
	else:
		broadcast_lobby_from_server()
		AppSession.lobby_updated.emit()


func _register_or_reconnect_participant(peer_id: int, tok: String, dname: String, pref_color: String) -> Dictionary:
	if _token_registry.has(tok):
		var rec: Dictionary = _token_registry[tok]
		if int(rec["connected_peer_id"]) > 0:
			return {"ok": false, "reason": "Это место уже подключено."}
		rec["connected_peer_id"] = peer_id
		rec["display_name"] = dname
		_peer_sessions[peer_id] = {"player_token": tok, "seat": int(rec["seat"]), "display_name": dname}
		_rebuild_lobby_seats_from_registry()
		return {"ok": true, "seat": int(rec["seat"]), "reconnected": true}

	if AppSession.engine != null:
		return {"ok": false, "reason": "Партия уже идёт; новые участники не могут занять чужие закрытые руки."}

	var max_seats := int(AppSession.content_pack.manifest.get("supported_seats_max", 4))
	if _token_registry.size() >= max_seats:
		return {"ok": false, "reason": "Все места в комнате (%d/%d) уже заняты." % [_token_registry.size(), max_seats]}

	var new_seat := _token_registry.size()
	var preset: Dictionary = AppSession.COLOR_PRESETS[new_seat % AppSession.COLOR_PRESETS.size()]
	var chosen_col := pref_color if new_seat == 0 else str(preset.id)
	_token_registry[tok] = {
		"seat": new_seat,
		"display_name": dname,
		"color_id": chosen_col,
		"marker": str(preset.marker),
		"ready": false,
		"is_host": (new_seat == 0),
		"connected_peer_id": peer_id
	}
	_peer_sessions[peer_id] = {"player_token": tok, "seat": new_seat, "display_name": dname}
	append_lobby_message("%s присоединился к столу (Место %d)." % [dname, new_seat + 1])
	_rebuild_lobby_seats_from_registry()
	return {"ok": true, "seat": new_seat, "reconnected": false}


func _rebuild_lobby_seats_from_registry() -> void:
	var seats: Array = []
	var ordered: Array = _token_registry.values()
	ordered.sort_custom(func(a, b): return int(a["seat"]) < int(b["seat"]))
	for item in ordered:
		seats.append({
			"seat": int(item["seat"]),
			"name": str(item["display_name"]) + ("" if int(item["connected_peer_id"]) > 0 else " (офлайн)"),
			"color_id": str(item["color_id"]),
			"marker": str(item["marker"]),
			"ready": bool(item["ready"]),
			"is_host": bool(item["is_host"]),
			"is_local_partner": false
		})
	AppSession.lobby_state["seats"] = seats


@rpc("any_peer", "reliable")
func _rpc_client_toggle_ready() -> void:
	if not is_authoritative() or AppSession.engine != null:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if not _peer_sessions.has(sender_id) or not _allow_rpc(sender_id):
		return
	var tok := str(_peer_sessions[sender_id]["player_token"])
	if _token_registry.has(tok):
		_token_registry[tok]["ready"] = not bool(_token_registry[tok]["ready"])
		_rebuild_lobby_seats_from_registry()
		broadcast_lobby_from_server()
		AppSession.lobby_updated.emit()


@rpc("any_peer", "reliable")
func _rpc_client_lobby_chat(msg: String) -> void:
	if not is_authoritative():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if not _peer_sessions.has(sender_id) or not _allow_rpc(sender_id):
		return
	var dname := str(_peer_sessions[sender_id]["display_name"])
	var clean := msg.left(240).strip_edges()
	if clean.is_empty():
		return
	append_lobby_message("%s: %s" % [dname, clean])
	broadcast_lobby_from_server()
	AppSession.lobby_updated.emit()


@rpc("any_peer", "reliable")
func _rpc_client_request_start() -> void:
	if not is_authoritative() or AppSession.engine != null:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if not _peer_sessions.has(sender_id) or not _allow_rpc(sender_id):
		return
	var seat := int(_peer_sessions[sender_id]["seat"])
	# Dedicated VPS allows seat 0 (room lead) to trigger start once all seats >= 2 are ready!
	if seat != 0:
		_rpc_action_feedback.rpc_id(sender_id, "Запустить матч может только ведущий комнаты (Место 1).", true)
		return
	var seats: Array = AppSession.lobby_state.get("seats", [])
	if seats.size() < 2:
		_rpc_action_feedback.rpc_id(sender_id, "Для старта нужно минимум 2 подключённых игрока.", true)
		return
	for record: Dictionary in _token_registry.values():
		if int(record["connected_peer_id"]) < 1 or not bool(record["ready"]):
			_rpc_action_feedback.rpc_id(sender_id, "Не все участники нажали «Готов».", true)
			return

	var res := RulesEngine.create_match(AppSession.content_pack, {
		"rules_mode": str(AppSession.lobby_state.get("rules_mode", "test_sandbox")),
		"seats": seats,
		"seed": randi()
	})
	if not res.ok:
		_rpc_action_feedback.rpc_id(sender_id, str(res.error), true)
		return

	AppSession.engine = res.engine
	AppSession._write_host_checkpoint()
	for pid in _peer_sessions.keys():
		var p_seat := int(_peer_sessions[pid]["seat"])
		var proj := AppSession.engine.state.build_player_projection(p_seat, AppSession.content_pack)
		if int(pid) != 1:
			_rpc_enter_table.rpc_id(int(pid), proj)
	if mode == "listen_host":
		AppSession.active_local_viewer_seat = 0
		AppSession.navigate_to(AppSession.SCREEN_TABLE)
		AppSession._broadcast_local_projection()


@rpc("any_peer", "reliable")
func _rpc_submit_match_command(client_cmd: Dictionary) -> void:
	if not is_authoritative() or AppSession.engine == null:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	if not _peer_sessions.has(sender_id) or not _allow_rpc(sender_id):
		return
	var action_key: Variant = client_cmd.get("action_key")
	var expected_version: Variant = client_cmd.get("expected_version")
	var action_type: Variant = client_cmd.get("type")
	var params: Variant = client_cmd.get("params", {})
	if typeof(action_key) != TYPE_STRING or action_key.is_empty() or action_key.length() > 96:
		return
	if typeof(expected_version) != TYPE_INT or typeof(action_type) != TYPE_STRING or action_type.length() > 48:
		return
	if typeof(params) != TYPE_DICTIONARY or params.size() > 8 or not _valid_command_params(params):
		return
	if action_type == "CANCEL_PREVIEW":
		return
	var verified_seat := int(_peer_sessions[sender_id]["seat"])
	var cmd := {
		"actor_seat": verified_seat,
		"action_key": "net:%d:%s" % [verified_seat, action_key],
		"expected_version": expected_version,
		"type": action_type,
		"params": params
	}
	var res := AppSession.engine.submit_action(cmd)
	if not bool(res.get("ok", false)):
		_rpc_action_feedback.rpc_id(sender_id, str(res.get("reason", "Действие отклонено ядром.")), true)
		return

	_rpc_action_feedback.rpc_id(sender_id, str(res.get("summary", "Выполнено.")), false)
	if not bool(res.get("deduplicated", false)) and not bool(res.get("preview_cancelled", false)):
		AppSession._write_host_checkpoint()
		broadcast_projections_from_server()


@rpc("authority", "reliable")
func _rpc_server_reject(reason: String) -> void:
	stop_network()
	AppSession.navigate_to(AppSession.SCREEN_HUB)
	AppSession.status_toast.emit("Отказ сервера: " + reason, true)


@rpc("authority", "reliable")
func _rpc_receive_lobby_state(remote_lobby: Dictionary) -> void:
	remote_lobby["room_code"] = str(get_meta("pending_room_code", ""))
	AppSession.lobby_state = remote_lobby
	if AppSession.current_screen != AppSession.SCREEN_LOBBY:
		AppSession.navigate_to(AppSession.SCREEN_LOBBY)
	AppSession.lobby_updated.emit()


@rpc("authority", "reliable")
func _rpc_enter_table(personal_projection: Dictionary) -> void:
	AppSession.remote_cached_projection = personal_projection
	AppSession.active_local_viewer_seat = int(personal_projection.get("viewer_seat", 0))
	AppSession.navigate_to(AppSession.SCREEN_TABLE)
	AppSession.match_projection_updated.emit(personal_projection)


@rpc("authority", "reliable")
func _rpc_receive_match_projection(personal_projection: Dictionary) -> void:
	AppSession.remote_cached_projection = personal_projection
	AppSession.active_local_viewer_seat = int(personal_projection.get("viewer_seat", 0))
	if str(personal_projection.get("phase", "")) == MatchState.PHASE_FINISHED:
		AppSession.navigate_to(AppSession.SCREEN_SUMMARY)
	AppSession.match_projection_updated.emit(personal_projection)


@rpc("authority", "reliable")
func _rpc_action_feedback(message: String, is_err: bool) -> void:
	if is_err:
		AppSession.last_rejection_reason = message
	AppSession.status_toast.emit(message, is_err)


func _valid_command_params(params: Dictionary) -> bool:
	for key: Variant in params:
		var value: Variant = params[key]
		match key:
			"instance_id", "slot", "cell_key", "direction", "target_side", "combat_id":
				if typeof(value) != TYPE_STRING or value.length() > 128:
					return false
			"rotation_deg":
				if typeof(value) != TYPE_INT or value not in [0, 90, 180, 270, -90, -180, -270]:
					return false
			"instance_ids":
				if typeof(value) != TYPE_ARRAY or value.size() > 64:
					return false
				for item: Variant in value:
					if typeof(item) != TYPE_STRING or item.length() > 128:
						return false
			_:
				return false
	return true


func _allow_rpc(peer_id: int) -> bool:
	var now := Time.get_ticks_msec()
	var window: Dictionary = _rpc_windows.get(peer_id, {"start": now, "count": 0})
	if now - int(window["start"]) >= 1000:
		window = {"start": now, "count": 0}
	if int(window["count"]) >= MAX_RPC_PER_SECOND:
		return false
	window["count"] = int(window["count"]) + 1
	_rpc_windows[peer_id] = window
	return true


func append_lobby_message(message: String) -> void:
	var chat: Array = AppSession.lobby_state["chat"]
	chat.append(message)
	if chat.size() > MAX_CHAT_LINES:
		chat.pop_front()


static func generate_room_code() -> String:
	return "TDQ-" + Crypto.new().generate_random_bytes(12).hex_encode().to_upper()


func _ensure_local_player_token() -> void:
	var tok_path := "user://player_reconnect_token.txt"
	if FileAccess.file_exists(tok_path):
		var saved := FileAccess.get_file_as_string(tok_path).strip_edges()
		if saved.begins_with("tok_") and saved.length() == 68:
			local_player_token = saved
			return
	local_player_token = "tok_" + Crypto.new().generate_random_bytes(32).hex_encode()
	var f := FileAccess.open(tok_path, FileAccess.WRITE)
	if f != null:
		f.store_string(local_player_token)
