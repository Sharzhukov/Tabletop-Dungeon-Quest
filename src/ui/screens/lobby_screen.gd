extends Control

var _code_lbl: Label
var _seats_vbox: VBoxContainer
var _mode_opt: OptionButton
var _ready_btn: Button
var _start_btn: Button
var _chat_log: RichTextLabel
var _chat_input: LineEdit


func _ready() -> void:
	AppSession.lobby_updated.connect(_refresh)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 32)
	margin.add_theme_constant_override("margin_right", 32)
	margin.add_theme_constant_override("margin_top", 54)
	margin.add_theme_constant_override("margin_bottom", 32)
	add_child(margin)

	var root_v := VBoxContainer.new()
	root_v.add_theme_constant_override("separation", 14)
	margin.add_child(root_v)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 12)
	root_v.add_child(top)

	var leave_btn := Button.new()
	leave_btn.text = "← Покинуть лобби"
	leave_btn.pressed.connect(func(): AppSession.leave_current_lobby())
	top.add_child(leave_btn)

	_code_lbl = Label.new()
	_code_lbl.add_theme_font_size_override("font_size", 22)
	_code_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(_code_lbl)

	var copy_btn := Button.new()
	copy_btn.text = "Копировать код"
	copy_btn.pressed.connect(func():
		DisplayServer.clipboard_set(str(AppSession.lobby_state.get("room_code", "")))
		AppSession.status_toast.emit("Код комнаты скопирован в буфер обмена.", false)
	)
	top.add_child(copy_btn)

	var regen_btn := Button.new()
	regen_btn.text = "Перевыпустить код"
	regen_btn.pressed.connect(func(): AppSession.regenerate_lobby_code())
	top.add_child(regen_btn)

	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 18)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_v.add_child(cols)

	# Seats panel
	var seats_panel := PanelContainer.new()
	seats_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(seats_panel)

	var sv := VBoxContainer.new()
	sv.add_theme_constant_override("separation", 10)
	seats_panel.add_child(sv)

	var shdr := HBoxContainer.new()
	sv.add_child(shdr)

	var stitle := Label.new()
	stitle.text = "Места за столом (2–4 активных, слоты 5–6 зарезервированы)"
	stitle.add_theme_font_size_override("font_size", 17)
	stitle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shdr.add_child(stitle)

	var add_seat_btn := Button.new()
	add_seat_btn.text = "+ Добавить место"
	add_seat_btn.pressed.connect(func(): AppSession.add_lobby_test_seat())
	shdr.add_child(add_seat_btn)

	var rem_seat_btn := Button.new()
	rem_seat_btn.text = "− Убрать место"
	rem_seat_btn.pressed.connect(func(): AppSession.remove_last_lobby_seat())
	shdr.add_child(rem_seat_btn)

	_seats_vbox = VBoxContainer.new()
	_seats_vbox.add_theme_constant_override("separation", 8)
	_seats_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sv.add_child(_seats_vbox)

	var action_bar := HBoxContainer.new()
	action_bar.add_theme_constant_override("separation", 12)
	sv.add_child(action_bar)

	_ready_btn = Button.new()
	_ready_btn.custom_minimum_size = Vector2(210, 42)
	_ready_btn.pressed.connect(func(): AppSession.toggle_host_ready())
	action_bar.add_child(_ready_btn)

	_start_btn = Button.new()
	_start_btn.text = "Начать партию за столом"
	_start_btn.custom_minimum_size = Vector2(240, 42)
	_start_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_start_btn.pressed.connect(func(): AppSession.start_match_from_lobby())
	action_bar.add_child(_start_btn)

	# Right panel: Rules & Chat
	var right_panel := PanelContainer.new()
	right_panel.custom_minimum_size.x = 430
	cols.add_child(right_panel)

	var rv := VBoxContainer.new()
	rv.add_theme_constant_override("separation", 10)
	right_panel.add_child(rv)

	var rtitle := Label.new()
	rtitle.text = "Параметры партии и набор"
	rtitle.add_theme_font_size_override("font_size", 17)
	rv.add_child(rtitle)

	var mode_lbl := Label.new()
	mode_lbl.text = "Режим правил (смена сбрасывает готовность):"
	rv.add_child(mode_lbl)

	_mode_opt = OptionButton.new()
	_mode_opt.add_item("Тестовый режим (авторский пакет заглушек)", 0)
	_mode_opt.add_item("Точные правила (требуется лицензированный каталог)", 1)
	_mode_opt.item_selected.connect(func(idx: int):
		AppSession.set_lobby_rules_mode("test_sandbox" if idx == 0 else "exact")
	)
	rv.add_child(_mode_opt)

	var rules_info := Label.new()
	rules_info.text = "• Таймер хода: Выключен (по умолчанию)\n• Зрители: Выключены\n• Домашние правила: Выключены"
	rules_info.modulate = Color(0.82, 0.78, 0.70)
	rv.add_child(rules_info)

	rv.add_child(HSeparator.new())

	var chat_hdr := Label.new()
	chat_hdr.text = "Чат комнаты"
	rv.add_child(chat_hdr)

	_chat_log = RichTextLabel.new()
	_chat_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_chat_log.scroll_following = true
	rv.add_child(_chat_log)

	var chat_row := HBoxContainer.new()
	rv.add_child(chat_row)

	_chat_input = LineEdit.new()
	_chat_input.placeholder_text = "Сообщение участникам..."
	_chat_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_chat_input.text_submitted.connect(func(t: String):
		AppSession.post_lobby_chat(t)
		_chat_input.clear()
	)
	chat_row.add_child(_chat_input)

	var send_btn := Button.new()
	send_btn.text = "Отправить"
	send_btn.pressed.connect(func():
		AppSession.post_lobby_chat(_chat_input.text)
		_chat_input.clear()
	)
	chat_row.add_child(send_btn)


func on_screen_activated() -> void:
	_refresh()


func _refresh() -> void:
	if AppSession.lobby_state.is_empty():
		return
	var st := AppSession.lobby_state
	var net_tag := str(st.get("network_mode", "offline"))
	var net_info := "Офлайн" if net_tag == "offline" else ("Онлайн UDP:%d" % int(st.get("port", 24770)))
	_code_lbl.text = "  Лобби %s • [%s] • Пакет: %s (%s)" % [
		str(st.get("room_code", "")),
		net_info,
		str(st.get("pack_id", "")),
		str(st.get("pack_version", ""))
	]

	_mode_opt.select(0 if str(st.get("rules_mode", "test_sandbox")) == "test_sandbox" else 1)

	for ch in _seats_vbox.get_children():
		ch.queue_free()

	var seats: Array = st.get("seats", [])
	var all_ready := not seats.is_empty()
	for s in seats:
		var is_rdy := bool(s.get("ready", false))
		all_ready = all_ready and is_rdy
		var row := PanelContainer.new()
		var hb := HBoxContainer.new()
		row.add_child(hb)

		var badge := Label.new()
		badge.text = "[Место %d • Маркер %s]  %s %s" % [
			int(s.get("seat", 0)) + 1,
			str(s.get("marker", "A")),
			str(s.get("name", "")),
			"★ Ведущий" if bool(s.get("is_host", false)) else ""
		]
		badge.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hb.add_child(badge)

		var status_lbl := Label.new()
		status_lbl.text = "ГОТОВ" if is_rdy else "НЕ ГОТОВ"
		status_lbl.modulate = Color(0.55, 0.92, 0.62) if is_rdy else Color(0.95, 0.68, 0.48)
		hb.add_child(status_lbl)

		_seats_vbox.add_child(row)

	var host_ready := seats.size() > 0 and bool(seats[0].get("ready", false))
	_ready_btn.text = "Снять готовность" if host_ready else "Подтвердить готовность"
	_start_btn.disabled = not all_ready

	_chat_log.clear()
	for line in st.get("chat", []):
		_chat_log.append_text("• " + str(line) + "\n")
