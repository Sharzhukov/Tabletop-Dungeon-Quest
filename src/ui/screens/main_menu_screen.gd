extends Control

var _resume_btn: Button
var _save_meta_label: Label
var _pack_badge: Label


func _ready() -> void:
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(600, 0)
	center.add_child(card)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 13)
	card.add_child(vbox)

	var title := Label.new()
	title.text = "Tabletop Dungeon Quest"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 32)
	title.modulate = Color(0.98, 0.88, 0.58)
	vbox.add_child(title)

	var sub := Label.new()
	sub.text = "Интерактивная 3D-настолка на бесконечном деревянном столе"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.modulate = Color(0.86, 0.78, 0.66)
	vbox.add_child(sub)

	_pack_badge = Label.new()
	_pack_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pack_badge.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_pack_badge.modulate = Color(0.74, 0.86, 0.76)
	vbox.add_child(_pack_badge)

	vbox.add_child(HSeparator.new())

	var quick_btn := Button.new()
	quick_btn.text = "Быстрый старт за 3D-столом (2 игрока)"
	quick_btn.icon = UiIcons.get_icon("swords")
	quick_btn.custom_minimum_size.y = 46
	quick_btn.pressed.connect(func(): AppSession.start_quick_demo_match())
	vbox.add_child(quick_btn)

	var hub_btn := Button.new()
	hub_btn.text = "Хаб и создание лобби (2–4 места)"
	hub_btn.icon = UiIcons.get_icon("compass")
	hub_btn.custom_minimum_size.y = 42
	hub_btn.pressed.connect(func(): AppSession.navigate_to(AppSession.SCREEN_HUB))
	vbox.add_child(hub_btn)

	_resume_btn = Button.new()
	_resume_btn.text = "Возобновить сохранённый стол"
	_resume_btn.icon = UiIcons.get_icon("scroll")
	_resume_btn.custom_minimum_size.y = 42
	_resume_btn.pressed.connect(func(): AppSession.resume_saved_match())
	vbox.add_child(_resume_btn)

	_save_meta_label = Label.new()
	_save_meta_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_save_meta_label.modulate = Color(0.75, 0.85, 0.78)
	_save_meta_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(_save_meta_label)

	var bottom_row := HBoxContainer.new()
	bottom_row.add_theme_constant_override("separation", 10)
	vbox.add_child(bottom_row)

	var settings_btn := Button.new()
	settings_btn.text = "Настройки (Экран / Звук)"
	settings_btn.icon = UiIcons.get_icon("settings")
	settings_btn.custom_minimum_size.y = 40
	settings_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	settings_btn.pressed.connect(func(): AppSession.navigate_to(AppSession.SCREEN_SETTINGS))
	bottom_row.add_child(settings_btn)

	var help_btn := Button.new()
	help_btn.text = "Правила и управление"
	help_btn.icon = UiIcons.get_icon("help")
	help_btn.custom_minimum_size.y = 40
	help_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	help_btn.pressed.connect(func(): AppSession.navigate_to(AppSession.SCREEN_HELP))
	bottom_row.add_child(help_btn)

	var quit_btn := Button.new()
	quit_btn.text = "Выход из игры"
	quit_btn.pressed.connect(func(): get_tree().quit())
	vbox.add_child(quit_btn)


func on_screen_activated() -> void:
	if AppSession.content_pack != null:
		var m := AppSession.content_pack.manifest
		_pack_badge.text = "Активный набор: %s (v%s) • Режим каталога: ТЕСТОВЫЙ" % [
			str(m.get("pack_name", m.get("pack_id", ""))),
			str(m.get("pack_version", ""))
		]
	else:
		_pack_badge.text = "Ошибка загрузки пакета: " + "; ".join(AppSession.pack_load_errors)

	var has_save := AppSession.has_saved_match()
	_resume_btn.disabled = not has_save
	if has_save:
		var meta := AppSession.get_saved_match_meta()
		_save_meta_label.text = "Последнее сохранение: %s • ход v%d" % [
			str(meta.get("saved_at", "")),
			int(meta.get("version", 1))
		]
	else:
		_save_meta_label.text = "Сохранённых партий пока нет."
