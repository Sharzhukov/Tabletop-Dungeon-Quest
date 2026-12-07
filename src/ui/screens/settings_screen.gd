extends Control

var _window_mode_opt: OptionButton
var _res_opt: OptionButton
var _ui_scale_slider: HSlider
var _ui_scale_val_lbl: Label
var _msaa_opt: OptionButton
var _shadows_chk: CheckBox
var _reduced_anim_chk: CheckBox

var _cam_speed_slider: HSlider
var _cam_speed_lbl: Label
var _invert_orbit_chk: CheckBox

var _master_slider: HSlider
var _music_slider: HSlider
var _ui_vol_slider: HSlider
var _sfx_slider: HSlider


func _ready() -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 40)
	margin.add_theme_constant_override("margin_right", 40)
	margin.add_theme_constant_override("margin_top", 32)
	margin.add_theme_constant_override("margin_bottom", 32)
	add_child(margin)

	var panel := PanelContainer.new()
	margin.add_child(panel)

	var root_v := VBoxContainer.new()
	root_v.add_theme_constant_override("separation", 14)
	panel.add_child(root_v)

	# Header
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 12)
	root_v.add_child(top)

	var back_btn := Button.new()
	back_btn.text = "← Назад"
	back_btn.custom_minimum_size = Vector2(120, 38)
	back_btn.pressed.connect(func(): AppSession.return_to_previous_screen())
	top.add_child(back_btn)

	var title := Label.new()
	title.text = "Настройки: Экран, Графика, Звук и Камера"
	title.add_theme_font_size_override("font_size", 22)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)

	var apply_btn := Button.new()
	apply_btn.text = "✓ Применить и сохранить"
	apply_btn.custom_minimum_size = Vector2(220, 38)
	apply_btn.pressed.connect(_apply_all)
	top.add_child(apply_btn)

	root_v.add_child(HSeparator.new())

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_v.add_child(scroll)

	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 24)
	cols.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(cols)

	# Column 1: Display & Graphics
	var col_video := VBoxContainer.new()
	col_video.add_theme_constant_override("separation", 10)
	col_video.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(col_video)

	col_video.add_child(_section_title("🖥 Окно, разрешение и интерфейс"))

	col_video.add_child(_lbl("Режим окна:"))
	_window_mode_opt = OptionButton.new()
	_window_mode_opt.add_item("Оконный режим", 0)
	_window_mode_opt.add_item("Развёрнутое окно (Maximized)", 1)
	_window_mode_opt.add_item("Полный экран (Fullscreen)", 2)
	col_video.add_child(_window_mode_opt)

	col_video.add_child(_lbl("Разрешение окна (для оконного режима):"))
	_res_opt = OptionButton.new()
	for i in range(AppSession.RESOLUTION_PRESETS.size()):
		var r: Vector2i = AppSession.RESOLUTION_PRESETS[i]
		_res_opt.add_item("%d × %d" % [r.x, r.y], i)
	col_video.add_child(_res_opt)

	var scale_row := HBoxContainer.new()
	col_video.add_child(scale_row)
	scale_row.add_child(_lbl("Масштаб интерфейса (UI Scale): "))
	_ui_scale_val_lbl = _lbl("100%")
	scale_row.add_child(_ui_scale_val_lbl)

	_ui_scale_slider = HSlider.new()
	_ui_scale_slider.min_value = 0.85
	_ui_scale_slider.max_value = 1.25
	_ui_scale_slider.step = 0.05
	_ui_scale_slider.value_changed.connect(func(v: float): _ui_scale_val_lbl.text = "%d%%" % roundi(v * 100.0))
	col_video.add_child(_ui_scale_slider)

	col_video.add_child(HSeparator.new())
	col_video.add_child(_section_title("✨ Качество 3D-графики"))

	col_video.add_child(_lbl("Сглаживание краёв (3D MSAA):"))
	_msaa_opt = OptionButton.new()
	_msaa_opt.add_item("Выключено (быстрее)", 0)
	_msaa_opt.add_item("2x MSAA (рекомендуется)", 1)
	_msaa_opt.add_item("4x MSAA (высокое качество)", 2)
	col_video.add_child(_msaa_opt)

	_shadows_chk = CheckBox.new()
	_shadows_chk.text = "Мягкие тени на столе и фигурках"
	col_video.add_child(_shadows_chk)

	_reduced_anim_chk = CheckBox.new()
	_reduced_anim_chk.text = "Уменьшить плавные переходы (мгновенная камера)"
	col_video.add_child(_reduced_anim_chk)

	# Column 2: Sound & Camera
	var col_audio := VBoxContainer.new()
	col_audio.add_theme_constant_override("separation", 10)
	col_audio.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(col_audio)

	col_audio.add_child(_section_title("🔊 Звук и атмосфера стола"))

	_master_slider = _add_volume_slider(col_audio, "Общая громкость:")
	_music_slider = _add_volume_slider(col_audio, "Фон и атмосфера зала:")
	_ui_vol_slider = _add_volume_slider(col_audio, "Звуки кнопок и меню:")
	_sfx_slider = _add_volume_slider(col_audio, "Звуки стола (тайлы, карты, бой):")

	var test_snd_btn := Button.new()
	test_snd_btn.text = "🔔 Проверить звук стола"
	test_snd_btn.pressed.connect(func():
		_preview_volumes_live()
		if AppSession.audio_fx != null:
			AppSession.audio_fx.play_sfx("victory")
	)
	col_audio.add_child(test_snd_btn)

	col_audio.add_child(HSeparator.new())
	col_audio.add_child(_section_title("🎥 Управление 3D-камерой"))

	var cs_row := HBoxContainer.new()
	col_audio.add_child(cs_row)
	cs_row.add_child(_lbl("Скорость перемещения камеры: "))
	_cam_speed_lbl = _lbl("100%")
	cs_row.add_child(_cam_speed_lbl)

	_cam_speed_slider = HSlider.new()
	_cam_speed_slider.min_value = 0.5
	_cam_speed_slider.max_value = 2.0
	_cam_speed_slider.step = 0.1
	_cam_speed_slider.value_changed.connect(func(v: float): _cam_speed_lbl.text = "%d%%" % roundi(v * 100.0))
	col_audio.add_child(_cam_speed_slider)

	_invert_orbit_chk = CheckBox.new()
	_invert_orbit_chk.text = "Инвертировать вращение орбиты камеры"
	col_audio.add_child(_invert_orbit_chk)


func on_screen_activated() -> void:
	var s := AppSession.user_settings
	_window_mode_opt.select(clampi(int(s.get("window_mode", 0)), 0, 2))
	_res_opt.select(clampi(int(s.get("resolution_index", 1)), 0, AppSession.RESOLUTION_PRESETS.size() - 1))
	_ui_scale_slider.value = float(s.get("ui_scale", 1.0))
	_ui_scale_val_lbl.text = "%d%%" % roundi(_ui_scale_slider.value * 100.0)
	_msaa_opt.select(clampi(int(s.get("msaa_level", 2)), 0, 2))
	_shadows_chk.button_pressed = bool(s.get("shadows_enabled", true))
	_reduced_anim_chk.button_pressed = bool(s.get("reduced_animations", false))

	_master_slider.value = float(s.get("master_volume", 0.85))
	_music_slider.value = float(s.get("music_volume", 0.40))
	_ui_vol_slider.value = float(s.get("ui_volume", 0.85))
	_sfx_slider.value = float(s.get("sfx_volume", 0.85))

	_cam_speed_slider.value = float(s.get("camera_speed", 1.0))
	_cam_speed_lbl.text = "%d%%" % roundi(_cam_speed_slider.value * 100.0)
	_invert_orbit_chk.button_pressed = bool(s.get("invert_orbit", false))


func _preview_volumes_live() -> void:
	if AppSession.audio_fx != null:
		AppSession.audio_fx.apply_volumes(
			_master_slider.value,
			_music_slider.value,
			_ui_vol_slider.value,
			_sfx_slider.value
		)


func _apply_all() -> void:
	AppSession.apply_settings({
		"window_mode": _window_mode_opt.selected,
		"resolution_index": _res_opt.selected,
		"ui_scale": _ui_scale_slider.value,
		"msaa_level": _msaa_opt.selected,
		"shadows_enabled": _shadows_chk.button_pressed,
		"reduced_animations": _reduced_anim_chk.button_pressed,
		"master_volume": _master_slider.value,
		"music_volume": _music_slider.value,
		"ui_volume": _ui_vol_slider.value,
		"sfx_volume": _sfx_slider.value,
		"camera_speed": _cam_speed_slider.value,
		"invert_orbit": _invert_orbit_chk.button_pressed
	}, true)
	AppSession.status_toast.emit("Настройки экрана, графики и звука применены и сохранены.", false)


func _add_volume_slider(parent: VBoxContainer, caption: String) -> HSlider:
	var hb := HBoxContainer.new()
	parent.add_child(hb)
	var l := _lbl(caption)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(l)
	var pct := _lbl("85%")
	hb.add_child(pct)

	var sl := HSlider.new()
	sl.min_value = 0.0
	sl.max_value = 1.0
	sl.step = 0.05
	sl.value_changed.connect(func(v: float):
		pct.text = "%d%%" % roundi(v * 100.0)
		_preview_volumes_live()
	)
	parent.add_child(sl)
	return sl


static func _section_title(txt: String) -> Label:
	var l := Label.new()
	l.text = txt
	l.add_theme_font_size_override("font_size", 18)
	l.modulate = Color(0.96, 0.82, 0.48)
	return l


static func _lbl(txt: String) -> Label:
	var l := Label.new()
	l.text = txt
	return l
