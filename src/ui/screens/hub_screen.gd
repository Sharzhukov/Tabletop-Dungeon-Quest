extends Control

var _name_edit: LineEdit
var _color_opt: OptionButton
var _vps_host_edit: LineEdit
var _vps_port_spin: SpinBox
var _join_code_edit: LineEdit
var _host_port_spin: SpinBox
var _host_code_edit: LineEdit
var _saved_info_lbl: Label


func _ready() -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 36)
	margin.add_theme_constant_override("margin_right", 36)
	margin.add_theme_constant_override("margin_top", 36)
	margin.add_theme_constant_override("margin_bottom", 36)
	add_child(margin)

	var root_v := VBoxContainer.new()
	root_v.add_theme_constant_override("separation", 14)
	margin.add_child(root_v)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	root_v.add_child(header)

	var back_btn := Button.new()
	back_btn.text = "← Главное меню"
	back_btn.pressed.connect(func(): AppSession.navigate_to(AppSession.SCREEN_MAIN_MENU))
	header.add_child(back_btn)

	var title := Label.new()
	title.text = "Хаб: Локальный стол и Онлайн через VPS (ENet UDP)"
	title.add_theme_font_size_override("font_size", 22)
	title.modulate = Color(0.98, 0.88, 0.56)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)

	var set_btn := Button.new()
	set_btn.text = "Настройки"
	set_btn.icon = UiIcons.get_icon("settings")
	set_btn.pressed.connect(func(): AppSession.navigate_to(AppSession.SCREEN_SETTINGS))
	header.add_child(set_btn)

	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 18)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_v.add_child(cols)

	# Column 1: Online VPS Connect & Host UDP Server
	var online_panel := PanelContainer.new()
	online_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(online_panel)

	var ov := VBoxContainer.new()
	ov.add_theme_constant_override("separation", 10)
	online_panel.add_child(ov)

	var o_title := Label.new()
	o_title.text = "Онлайн для друзей: подключение к VPS по IP и UDP-порту"
	o_title.add_theme_font_size_override("font_size", 18)
	o_title.modulate = Color(0.56, 0.92, 0.78)
	ov.add_child(o_title)

	var ip_port_row := HBoxContainer.new()
	ip_port_row.add_theme_constant_override("separation", 10)
	ov.add_child(ip_port_row)

	var ip_box := VBoxContainer.new()
	ip_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ip_port_row.add_child(ip_box)
	ip_box.add_child(_make_label("IP-адрес или домен VPS:"))
	_vps_host_edit = LineEdit.new()
	_vps_host_edit.placeholder_text = "Например: 203.0.113.42"
	ip_box.add_child(_vps_host_edit)

	var port_box := VBoxContainer.new()
	ip_port_row.add_child(port_box)
	port_box.add_child(_make_label("UDP Порт:"))
	_vps_port_spin = SpinBox.new()
	_vps_port_spin.min_value = 1024
	_vps_port_spin.max_value = 65535
	_vps_port_spin.step = 1
	_vps_port_spin.value = 24770
	_vps_port_spin.custom_minimum_size.x = 120
	port_box.add_child(_vps_port_spin)

	var code_row := HBoxContainer.new()
	code_row.add_theme_constant_override("separation", 10)
	ov.add_child(code_row)

	_join_code_edit = LineEdit.new()
	_join_code_edit.placeholder_text = "Код закрытой комнаты"
	_join_code_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	code_row.add_child(_join_code_edit)

	var join_btn := Button.new()
	join_btn.text = "Подключиться к VPS"
	join_btn.icon = UiIcons.get_icon("compass")
	join_btn.custom_minimum_size = Vector2(210, 40)
	join_btn.pressed.connect(func():
		_persist_profile()
		AppSession.connect_online_vps(_vps_host_edit.text, int(_vps_port_spin.value), _join_code_edit.text)
	)
	code_row.add_child(join_btn)

	ov.add_child(HSeparator.new())

	var host_hdr := Label.new()
	host_hdr.text = "Поднять собственный UDP-хост (LAN / прямой порт):"
	host_hdr.add_theme_font_size_override("font_size", 16)
	host_hdr.modulate = Color(0.96, 0.84, 0.52)
	ov.add_child(host_hdr)

	var host_row := HBoxContainer.new()
	host_row.add_theme_constant_override("separation", 10)
	ov.add_child(host_row)

	_host_port_spin = SpinBox.new()
	_host_port_spin.min_value = 1024
	_host_port_spin.max_value = 65535
	_host_port_spin.value = 24770
	_host_port_spin.prefix = "UDP:"
	_host_port_spin.custom_minimum_size.x = 135
	host_row.add_child(_host_port_spin)

	_host_code_edit = LineEdit.new()
	_host_code_edit.placeholder_text = "Свой код от 20 символов или авто"
	_host_code_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host_row.add_child(_host_code_edit)

	var host_btn := Button.new()
	host_btn.text = "Запустить UDP-хост"
	host_btn.custom_minimum_size.y = 38
	host_btn.pressed.connect(func():
		_persist_profile()
		AppSession.host_online_lobby(int(_host_port_spin.value), _host_code_edit.text.strip_edges().to_upper())
	)
	host_row.add_child(host_btn)

	ov.add_child(HSeparator.new())

	var local_hdr := Label.new()
	local_hdr.text = "Офлайн / Hot-Seat на одном ПК (2–4 места):"
	local_hdr.add_theme_font_size_override("font_size", 16)
	ov.add_child(local_hdr)

	var create_local_btn := Button.new()
	create_local_btn.text = "Создать локальное лобби без сети"
	create_local_btn.custom_minimum_size.y = 40
	create_local_btn.pressed.connect(func():
		_persist_profile()
		AppSession.create_lobby()
	)
	ov.add_child(create_local_btn)

	# Column 2: Profile & Saved Checkpoints
	var prof_panel := PanelContainer.new()
	prof_panel.custom_minimum_size.x = 410
	cols.add_child(prof_panel)

	var pv := VBoxContainer.new()
	pv.add_theme_constant_override("separation", 11)
	prof_panel.add_child(pv)

	var p_title := Label.new()
	p_title.text = "Профиль искателя и сохранения"
	p_title.add_theme_font_size_override("font_size", 18)
	p_title.modulate = Color(0.96, 0.84, 0.52)
	pv.add_child(p_title)

	pv.add_child(_make_label("Ваше имя за столом:"))
	_name_edit = LineEdit.new()
	pv.add_child(_name_edit)

	pv.add_child(_make_label("Класс и цвет фигурки:"))
	_color_opt = OptionButton.new()
	for preset in AppSession.COLOR_PRESETS:
		_color_opt.add_item("[%s] %s" % [preset.marker, preset.label])
	pv.add_child(_color_opt)

	var save_prof_btn := Button.new()
	save_prof_btn.text = "Сохранить профиль"
	save_prof_btn.pressed.connect(func():
		_persist_profile()
		AppSession.status_toast.emit("Профиль сохранён.", false)
	)
	pv.add_child(save_prof_btn)

	pv.add_child(HSeparator.new())

	var save_hdr := Label.new()
	save_hdr.text = "Автосохранение хоста:"
	save_hdr.modulate = Color(0.96, 0.84, 0.52)
	pv.add_child(save_hdr)

	_saved_info_lbl = Label.new()
	_saved_info_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pv.add_child(_saved_info_lbl)

	var resume_btn := Button.new()
	resume_btn.text = "Возобновить сохранённый матч"
	resume_btn.icon = UiIcons.get_icon("scroll")
	resume_btn.pressed.connect(func(): AppSession.resume_saved_match())
	pv.add_child(resume_btn)


func on_screen_activated() -> void:
	_name_edit.text = str(AppSession.guest_profile.get("display_name", "Искатель"))
	_vps_host_edit.text = str(AppSession.guest_profile.get("last_vps_host", "127.0.0.1"))
	var last_p := int(AppSession.guest_profile.get("last_vps_port", 24770))
	_vps_port_spin.value = last_p
	_host_port_spin.value = last_p

	var pref_col := str(AppSession.guest_profile.get("preferred_color", "amber"))
	for i in range(AppSession.COLOR_PRESETS.size()):
		if AppSession.COLOR_PRESETS[i].id == pref_col:
			_color_opt.select(i)
			break

	if AppSession.has_saved_match():
		var meta := AppSession.get_saved_match_meta()
		_saved_info_lbl.text = "Снимок %s (ход v%d, этап: %s, сохранён %s)" % [
			str(meta.get("match_id", "")),
			int(meta.get("version", 1)),
			str(meta.get("phase", "")),
			str(meta.get("saved_at", ""))
		]
	else:
		_saved_info_lbl.text = "Нет активных сохранений."


func _persist_profile() -> void:
	var sel_idx := maxi(0, _color_opt.selected)
	var col_id := str(AppSession.COLOR_PRESETS[sel_idx].id)
	var clean_name := _name_edit.text.strip_edges()
	if clean_name.is_empty():
		clean_name = "Искатель"
	AppSession.save_profile({
		"display_name": clean_name,
		"preferred_color": col_id,
		"last_vps_host": _vps_host_edit.text.strip_edges(),
		"last_vps_port": int(_vps_port_spin.value)
	})


static func _make_label(txt: String) -> Label:
	var l := Label.new()
	l.text = txt
	return l
