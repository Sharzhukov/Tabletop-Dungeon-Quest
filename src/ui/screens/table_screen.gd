extends Control

var _viewport_container: SubViewportContainer
var _sub_viewport: SubViewport
var _board_3d: BoardView3D

var _hud_root: Control
var _mandatory_banner: PanelContainer
var _mandatory_label: Label

var _phase_badge_lbl: Label
var _seat_switcher: OptionButton
var _top_cam_btn: Button

var _val_level_lbl: Label
var _val_hp_lbl: Label
var _val_mp_lbl: Label
var _val_gold_lbl: Label
var _val_room_lbl: Label

var _guide_banner: PanelContainer
var _guide_lbl: Label

# Left dock
var _rot_btn: Button
var _hover_cell_lbl: Label
var _btn_dir_n: Button
var _btn_dir_w: Button
var _btn_dir_e: Button
var _btn_dir_s: Button
var _search_btn: Button
var _sell_level_btn: Button
var _fight_btn: Button
var _boss_btn: Button
var _end_turn_btn: Button

# Pending Room Tile Inspector Panel (shows exact room title, rules, and N/E/S/W exits while rotating!)
var _tile_inspector_panel: PanelContainer
var _tile_insp_title_lbl: Label
var _tile_insp_rules_lbl: Label
var _tile_insp_exits_lbl: Label
var _tile_insp_status_lbl: Label
var _tile_insp_place_btn: Button

# Right dock
var _combat_panel: PanelContainer
var _combat_info_lbl: RichTextLabel
var _pass_reaction_btn: Button
var _journal_box: RichTextLabel

# Bottom tray
var _tabs: TabContainer
var _hand_hbox: HBoxContainer
var _equip_lbl: Label
var _discard_lbl: Label

# Center modal
var _card_modal: PanelContainer
var _modal_icon_rect: TextureRect
var _modal_tag_lbl: Label
var _modal_title_lbl: Label
var _modal_body_lbl: Label
var _modal_btn_primary: Button
var _modal_btn_secondary: Button
var _selected_card: Dictionary = {}
var _card_flipped_back: bool = false

var _explore_rotation_deg: int = 0


func _ready() -> void:
	AppSession.match_projection_updated.connect(_on_projection_updated)

	_viewport_container = SubViewportContainer.new()
	_viewport_container.stretch = true
	_viewport_container.set_anchors_preset(Control.PRESET_FULL_RECT)
	_viewport_container.gui_input.connect(_on_viewport_gui_input)
	add_child(_viewport_container)

	_sub_viewport = SubViewport.new()
	_sub_viewport.handle_input_locally = false
	_sub_viewport.msaa_3d = Viewport.MSAA_4X
	_viewport_container.add_child(_sub_viewport)

	_board_3d = BoardView3D.new()
	_board_3d.board_cell_clicked.connect(_on_board_cell_clicked)
	_board_3d.board_cell_hovered.connect(_on_board_cell_hovered)
	_sub_viewport.add_child(_board_3d)

	_mandatory_banner = PanelContainer.new()
	_mandatory_banner.visible = false
	_mandatory_banner.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_mandatory_banner.offset_left = 340
	_mandatory_banner.offset_right = -340
	_mandatory_banner.offset_top = 108
	_mandatory_banner.offset_bottom = 152
	add_child(_mandatory_banner)

	_mandatory_label = Label.new()
	_mandatory_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_mandatory_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_mandatory_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_mandatory_label.modulate = Color(1.0, 0.88, 0.48)
	_mandatory_banner.add_child(_mandatory_label)

	_hud_root = Control.new()
	_hud_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_hud_root)

	_build_responsive_top_header()
	_build_left_compass_and_actions()
	_build_pending_tile_inspector()
	_build_right_combat_and_journal()
	_build_floating_guide_pill()
	_build_bottom_cards_tray()
	_build_center_card_modal()


func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or not (event is InputEventKey):
		return
	var ke := event as InputEventKey
	if not ke.pressed or ke.echo:
		return
	match ke.keycode:
		KEY_R:
			_rotate_ghost_90()
		KEY_F:
			_focus_my_pawn()
		KEY_TAB:
			_hud_root.visible = not _hud_root.visible
		KEY_ENTER, KEY_KP_ENTER:
			if _tile_inspector_panel.visible and not _tile_insp_place_btn.disabled:
				_commit_pending_tile()
		KEY_ESCAPE:
			if _card_modal.visible:
				_card_modal.visible = false


func on_screen_activated() -> void:
	var proj := AppSession.get_current_projection()
	if not proj.is_empty():
		_on_projection_updated(proj)
		_board_3d.focus_whole_board(proj.get("board_cells", {}))


func _on_viewport_gui_input(event: InputEvent) -> void:
	var local_p := Vector2(-1, -1)
	if event is InputEventMouse:
		local_p = (event as InputEventMouse).position
	_board_3d.handle_viewport_input(event, local_p)


func _on_board_cell_hovered(coords: Vector2i, dir_from_player: String, is_explored: bool) -> void:
	var proj := AppSession.get_current_projection()
	var pending: Dictionary = proj.get("pending_exploration", {})
	if not pending.is_empty():
		var dest_key := str(pending.get("dest_key", ""))
		if MatchState.cell_key(coords) == dest_key:
			_hover_cell_lbl.text = "ЛКМ: Установить «%s» (%d°)" % [str(pending.get("title", "")), _explore_rotation_deg]
		else:
			_hover_cell_lbl.text = "Поверните [R] и установите «%s» в (%s)" % [str(pending.get("title", "")), dest_key]
		return

	var viewer_mp := _get_viewer_mp(proj)
	if dir_from_player.is_empty():
		_hover_cell_lbl.text = "Клетка стола (%d, %d)" % [coords.x, coords.y]
	elif viewer_mp <= 0:
		_hover_cell_lbl.text = "ОД = 0 (завершите ход или начните бой)"
	elif is_explored:
		_hover_cell_lbl.text = "ЛКМ: Войти на %s (%d, %d)" % [_human_dir(dir_from_player), coords.x, coords.y]
	else:
		_hover_cell_lbl.text = "ЛКМ: Открыть тайл комнаты на %s" % _human_dir(dir_from_player)


func _on_board_cell_clicked(coords: Vector2i, dir_from_player: String, is_explored: bool) -> void:
	var proj := AppSession.get_current_projection()
	var pending: Dictionary = proj.get("pending_exploration", {})
	if not pending.is_empty():
		var dest_key := str(pending.get("dest_key", ""))
		if MatchState.cell_key(coords) == dest_key:
			_commit_pending_tile()
		else:
			_board_3d.focus_cell(dest_key)
		return

	if dir_from_player.is_empty():
		if is_explored:
			_board_3d.focus_cell(MatchState.cell_key(coords))
		return
	_execute_direction_step_or_explore(dir_from_player)


func _execute_direction_step_or_explore(dir_code: String) -> void:
	var proj := AppSession.get_current_projection()
	var pending: Dictionary = proj.get("pending_exploration", {})
	if not pending.is_empty():
		if str(pending.get("direction", "")) == dir_code:
			_commit_pending_tile()
		else:
			AppSession.status_toast.emit("Сначала установите уже открытую комнату «%s»!" % str(pending.get("title", "")), true)
		return

	var viewer_seat := int(proj.get("viewer_seat", 0))
	var cur_key := "0,0"
	for p in proj.get("players", []):
		if int(p.get("seat", -1)) == viewer_seat:
			cur_key = str(p.get("cell_key", "0,0"))
			break
	var dest_coords: Vector2i = MatchState.parse_cell_key(cur_key) + RulesEngine.DIR_OFFSETS[dir_code]
	var dest_key := MatchState.cell_key(dest_coords)
	var cells: Dictionary = proj.get("board_cells", {})

	if cells.has(dest_key):
		AppSession.dispatch_player_command("MOVE_STEP", {"direction": dir_code})
	else:
		# Step 1 of authentic tabletop exploration: draw & reveal room tile, auto-snap to first valid angle!
		var res := AppSession.dispatch_player_command("BEGIN_EXPLORATION", {"direction": dir_code})
		if bool(res.get("ok", false)):
			_auto_select_first_valid_rotation()


func _commit_pending_tile() -> void:
	AppSession.dispatch_player_command("COMMIT_EXPLORATION", {
		"rotation_deg": _explore_rotation_deg
	})


func _auto_select_first_valid_rotation() -> void:
	for angle in [0, 90, 180, 270]:
		if _board_3d.is_pending_orientation_legal(angle):
			_explore_rotation_deg = angle
			_rot_btn.text = "%d° [R]" % _explore_rotation_deg
			_board_3d.set_ghost_rotation(_explore_rotation_deg)
			_refresh_tile_inspector(AppSession.get_current_projection())
			return


func _build_responsive_top_header() -> void:
	var header_panel := PanelContainer.new()
	header_panel.set_anchors_preset(Control.PRESET_TOP_WIDE)
	header_panel.offset_left = 12
	header_panel.offset_right = -12
	header_panel.offset_top = 10
	header_panel.offset_bottom = 102
	_hud_root.add_child(header_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	header_panel.add_child(vbox)

	var row1 := HBoxContainer.new()
	row1.add_theme_constant_override("separation", 10)
	vbox.add_child(row1)

	var menu_btn := _icon_btn("Меню", "menu")
	menu_btn.pressed.connect(func(): AppSession.navigate_to(AppSession.SCREEN_MAIN_MENU))
	row1.add_child(menu_btn)

	_phase_badge_lbl = Label.new()
	_phase_badge_lbl.add_theme_font_size_override("font_size", 17)
	_phase_badge_lbl.modulate = Color(0.98, 0.88, 0.56)
	_phase_badge_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row1.add_child(_phase_badge_lbl)

	var my_pawn_btn := _icon_btn("Моя фишка [F]", "target")
	my_pawn_btn.pressed.connect(_focus_my_pawn)
	row1.add_child(my_pawn_btn)

	var whole_btn := _icon_btn("Вся доска", "map")
	whole_btn.pressed.connect(func():
		_board_3d.focus_whole_board(AppSession.get_current_projection().get("board_cells", {}))
	)
	row1.add_child(whole_btn)

	_top_cam_btn = _icon_btn("Вид сверху", "camera")
	_top_cam_btn.pressed.connect(func():
		var td := _board_3d.toggle_top_down()
		_top_cam_btn.text = "Наклон 45°" if td else "Вид сверху"
	)
	row1.add_child(_top_cam_btn)

	var settings_btn := _icon_btn("Настройки", "settings")
	settings_btn.pressed.connect(func(): AppSession.navigate_to(AppSession.SCREEN_SETTINGS))
	row1.add_child(settings_btn)

	var help_btn := _icon_btn("Правила и управление", "help")
	help_btn.pressed.connect(func(): AppSession.navigate_to(AppSession.SCREEN_HELP))
	row1.add_child(help_btn)

	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 10)
	vbox.add_child(row2)

	_val_level_lbl = _add_stat_pill(row2, "level", "Уровень 1", Color(0.98, 0.86, 0.44))
	_val_hp_lbl = _add_stat_pill(row2, "heart", "ОЗ 4 / 4", Color(0.98, 0.62, 0.62))
	_val_mp_lbl = _add_stat_pill(row2, "boot", "ОД: 3", Color(0.58, 0.94, 0.76))
	_val_gold_lbl = _add_stat_pill(row2, "coin", "Золото: 0", Color(0.96, 0.80, 0.38))
	_val_room_lbl = _add_stat_pill(row2, "pin", "Вход (0, 0)", Color(0.84, 0.88, 0.96))

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row2.add_child(spacer)

	var seat_caption := Label.new()
	seat_caption.text = "Активный обзор:"
	seat_caption.modulate = Color(0.84, 0.78, 0.68)
	row2.add_child(seat_caption)

	_seat_switcher = OptionButton.new()
	_seat_switcher.custom_minimum_size.x = 240
	_seat_switcher.item_selected.connect(func(idx: int):
		AppSession.set_local_viewer_seat(_seat_switcher.get_item_id(idx))
	)
	row2.add_child(_seat_switcher)


func _build_pending_tile_inspector() -> void:
	# Dedicated Room Tile Card Panel right below the left compass when a new tile is drawn!
	_tile_inspector_panel = PanelContainer.new()
	_tile_inspector_panel.visible = false
	_tile_inspector_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_tile_inspector_panel.offset_left = 12
	_tile_inspector_panel.offset_top = 602
	_tile_inspector_panel.offset_right = 335
	_tile_inspector_panel.offset_bottom = 780
	_hud_root.add_child(_tile_inspector_panel)

	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.16, 0.13, 0.10, 0.97)
	sb.border_color = Color(0.42, 0.90, 0.62, 0.95)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(11)
	_tile_inspector_panel.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	_tile_inspector_panel.add_child(vb)

	vb.add_child(_header_with_icon("map", "Вытянута новая комната!"))

	_tile_insp_title_lbl = Label.new()
	_tile_insp_title_lbl.add_theme_font_size_override("font_size", 17)
	_tile_insp_title_lbl.modulate = Color(0.99, 0.91, 0.62)
	vb.add_child(_tile_insp_title_lbl)

	_tile_insp_rules_lbl = Label.new()
	_tile_insp_rules_lbl.add_theme_font_size_override("font_size", 12)
	_tile_insp_rules_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tile_insp_rules_lbl.modulate = Color(0.86, 0.86, 0.82)
	vb.add_child(_tile_insp_rules_lbl)

	_tile_insp_exits_lbl = Label.new()
	_tile_insp_exits_lbl.add_theme_font_size_override("font_size", 12)
	_tile_insp_exits_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tile_insp_exits_lbl.modulate = Color(0.76, 0.88, 0.98)
	vb.add_child(_tile_insp_exits_lbl)

	_tile_insp_status_lbl = Label.new()
	_tile_insp_status_lbl.add_theme_font_size_override("font_size", 12)
	vb.add_child(_tile_insp_status_lbl)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 8)
	vb.add_child(btn_row)

	var rot_here_btn := _icon_btn("Повернуть [R]", "rotate")
	rot_here_btn.pressed.connect(_rotate_ghost_90)
	btn_row.add_child(rot_here_btn)

	_tile_insp_place_btn = _icon_btn("Установить [Enter]", "end_turn")
	_tile_insp_place_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tile_insp_place_btn.pressed.connect(_commit_pending_tile)
	btn_row.add_child(_tile_insp_place_btn)


func _build_floating_guide_pill() -> void:
	_guide_banner = PanelContainer.new()
	_guide_banner.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_guide_banner.offset_left = -430
	_guide_banner.offset_right = 430
	_guide_banner.offset_top = -278
	_guide_banner.offset_bottom = -238
	_hud_root.add_child(_guide_banner)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 8)
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	_guide_banner.add_child(hb)

	var ic := TextureRect.new()
	ic.texture = UiIcons.get_icon("bulb")
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.custom_minimum_size = Vector2(18, 18)
	hb.add_child(ic)

	_guide_lbl = Label.new()
	_guide_lbl.modulate = Color(0.82, 0.90, 1.0)
	_guide_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hb.add_child(_guide_lbl)


func _build_left_compass_and_actions() -> void:
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.offset_left = 12
	panel.offset_top = 112
	panel.offset_right = 296
	panel.offset_bottom = 594
	_hud_root.add_child(panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 9)
	panel.add_child(vb)

	vb.add_child(_header_with_icon("compass", "Движение и исследование"))

	_hover_cell_lbl = Label.new()
	_hover_cell_lbl.text = "Кликните по золотой рамке вокруг комнаты на столе"
	_hover_cell_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hover_cell_lbl.add_theme_font_size_override("font_size", 13)
	_hover_cell_lbl.modulate = Color(0.82, 0.86, 0.80)
	vb.add_child(_hover_cell_lbl)

	var compass := GridContainer.new()
	compass.columns = 3
	compass.add_theme_constant_override("h_separation", 6)
	compass.add_theme_constant_override("v_separation", 6)
	vb.add_child(compass)

	compass.add_child(Control.new())
	_btn_dir_n = _make_compass_btn("▲ Север", "N")
	compass.add_child(_btn_dir_n)
	compass.add_child(Control.new())

	_btn_dir_w = _make_compass_btn("◄ Запад", "W")
	compass.add_child(_btn_dir_w)

	_rot_btn = _icon_btn("0° [R]", "rotate")
	_rot_btn.custom_minimum_size = Vector2(82, 44)
	_rot_btn.tooltip_text = "Повернуть открытый тайл комнаты на 90° (клавиша R)"
	_rot_btn.pressed.connect(_rotate_ghost_90)
	compass.add_child(_rot_btn)

	_btn_dir_e = _make_compass_btn("Восток ►", "E")
	compass.add_child(_btn_dir_e)

	compass.add_child(Control.new())
	_btn_dir_s = _make_compass_btn("▼ Юг", "S")
	compass.add_child(_btn_dir_s)
	compass.add_child(Control.new())

	vb.add_child(HSeparator.new())
	vb.add_child(_header_with_icon("swords", "Действия в комнате"))

	_search_btn = _icon_btn("Обыскать комнату (1 ОД)", "chest")
	_search_btn.custom_minimum_size.y = 36
	_search_btn.pressed.connect(func(): AppSession.dispatch_player_command("SEARCH_ROOM"))
	vb.add_child(_search_btn)

	_fight_btn = _icon_btn("Начать бой с существом", "swords")
	_fight_btn.custom_minimum_size.y = 36
	_fight_btn.pressed.connect(func(): AppSession.dispatch_player_command("START_TEST_COMBAT"))
	vb.add_child(_fight_btn)

	_boss_btn = _icon_btn("Бой с БОССОМ у Входа!", "level")
	_boss_btn.custom_minimum_size.y = 38
	_boss_btn.visible = false
	_boss_btn.pressed.connect(func(): AppSession.dispatch_player_command("CHALLENGE_BOSS"))
	vb.add_child(_boss_btn)

	_sell_level_btn = _icon_btn("1000 золота → +1 Ур.", "coin")
	_sell_level_btn.custom_minimum_size.y = 34
	_sell_level_btn.pressed.connect(func(): AppSession.dispatch_player_command("SELL_ITEMS_FOR_LEVEL", {"instance_ids": []}))
	vb.add_child(_sell_level_btn)

	_end_turn_btn = _icon_btn("Завершить свой ход", "end_turn")
	_end_turn_btn.custom_minimum_size.y = 38
	_end_turn_btn.pressed.connect(func(): AppSession.dispatch_player_command("END_TURN"))
	vb.add_child(_end_turn_btn)


func _make_compass_btn(caption: String, dir_code: String) -> Button:
	var b := Button.new()
	b.text = caption
	b.custom_minimum_size = Vector2(82, 42)
	b.pressed.connect(func(): _execute_direction_step_or_explore(dir_code))
	return b


func _build_right_combat_and_journal() -> void:
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	panel.offset_left = -352
	panel.offset_right = -12
	panel.offset_top = 112
	panel.offset_bottom = 508
	_hud_root.add_child(panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	panel.add_child(vb)

	_combat_panel = PanelContainer.new()
	_combat_panel.visible = false
	vb.add_child(_combat_panel)

	var cv := VBoxContainer.new()
	cv.add_theme_constant_override("separation", 6)
	_combat_panel.add_child(cv)

	cv.add_child(_header_with_icon("swords", "Активный бой (Окно реакций)"))

	_combat_info_lbl = RichTextLabel.new()
	_combat_info_lbl.fit_content = true
	_combat_info_lbl.custom_minimum_size.y = 95
	cv.add_child(_combat_info_lbl)

	_pass_reaction_btn = Button.new()
	_pass_reaction_btn.text = "Пас (не играть карту реакции)"
	_pass_reaction_btn.custom_minimum_size.y = 38
	_pass_reaction_btn.pressed.connect(func(): AppSession.dispatch_player_command("PASS_REACTION"))
	cv.add_child(_pass_reaction_btn)

	vb.add_child(_header_with_icon("scroll", "Хроника стола"))

	_journal_box = RichTextLabel.new()
	_journal_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_journal_box.scroll_following = true
	vb.add_child(_journal_box)


func _build_bottom_cards_tray() -> void:
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	panel.offset_left = 12
	panel.offset_right = -12
	panel.offset_top = -230
	panel.offset_bottom = -10
	_hud_root.add_child(panel)

	_tabs = TabContainer.new()
	panel.add_child(_tabs)

	var hand_scroll := ScrollContainer.new()
	hand_scroll.name = "Ваши карты в руке"
	hand_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_tabs.add_child(hand_scroll)
	_tabs.set_tab_icon(0, UiIcons.get_icon("cards"))

	var hand_margin := MarginContainer.new()
	hand_margin.add_theme_constant_override("margin_top", 6)
	hand_margin.add_theme_constant_override("margin_bottom", 4)
	hand_margin.add_theme_constant_override("margin_left", 4)
	hand_margin.add_theme_constant_override("margin_right", 4)
	hand_scroll.add_child(hand_margin)

	_hand_hbox = HBoxContainer.new()
	_hand_hbox.add_theme_constant_override("separation", 14)
	hand_margin.add_child(_hand_hbox)

	var equip_box := HBoxContainer.new()
	equip_box.name = "Снаряжение и активные бонусы"
	equip_box.add_theme_constant_override("separation", 16)
	_tabs.add_child(equip_box)
	_tabs.set_tab_icon(1, UiIcons.get_icon("shield"))

	_equip_lbl = Label.new()
	_equip_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_equip_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	equip_box.add_child(_equip_lbl)

	var unequip_btn := _icon_btn("Снять предмет в руку", "shield")
	unequip_btn.custom_minimum_size = Vector2(230, 42)
	unequip_btn.pressed.connect(func(): AppSession.dispatch_player_command("UNEQUIP_SLOT", {"slot": "hand_1"}))
	equip_box.add_child(unequip_btn)

	var discard_box := VBoxContainer.new()
	discard_box.name = "Запас комнат, колоды и сброс"
	_tabs.add_child(discard_box)
	_tabs.set_tab_icon(2, UiIcons.get_icon("chest"))

	_discard_lbl = Label.new()
	_discard_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	discard_box.add_child(_discard_lbl)


func _build_center_card_modal() -> void:
	_card_modal = PanelContainer.new()
	_card_modal.visible = false
	_card_modal.set_anchors_preset(Control.PRESET_CENTER)
	_card_modal.offset_left = -225
	_card_modal.offset_right = 225
	_card_modal.offset_top = -165
	_card_modal.offset_bottom = 135
	add_child(_card_modal)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	_card_modal.add_child(vb)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	vb.add_child(top)

	_modal_icon_rect = TextureRect.new()
	_modal_icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_modal_icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_modal_icon_rect.custom_minimum_size = Vector2(20, 20)
	top.add_child(_modal_icon_rect)

	_modal_tag_lbl = Label.new()
	_modal_tag_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(_modal_tag_lbl)

	var close_btn := Button.new()
	close_btn.text = "✕"
	close_btn.pressed.connect(func(): _card_modal.visible = false)
	top.add_child(close_btn)

	_modal_title_lbl = Label.new()
	_modal_title_lbl.add_theme_font_size_override("font_size", 21)
	_modal_title_lbl.modulate = Color(0.98, 0.88, 0.56)
	vb.add_child(_modal_title_lbl)

	vb.add_child(HSeparator.new())

	_modal_body_lbl = Label.new()
	_modal_body_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_modal_body_lbl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(_modal_body_lbl)

	var act_row := HBoxContainer.new()
	act_row.add_theme_constant_override("separation", 8)
	vb.add_child(act_row)

	var flip_btn := _icon_btn("Рубашка", "rotate")
	flip_btn.pressed.connect(func():
		_card_flipped_back = not _card_flipped_back
		_refresh_card_modal()
		if not _selected_card.is_empty():
			AppSession.dispatch_player_command("INSPECT_HAND_CARD", {"instance_id": str(_selected_card.get("instance_id", ""))})
	)
	act_row.add_child(flip_btn)

	_modal_btn_primary = Button.new()
	_modal_btn_primary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_modal_btn_primary.pressed.connect(func(): _play_selected_card("player"))
	act_row.add_child(_modal_btn_primary)

	_modal_btn_secondary = Button.new()
	_modal_btn_secondary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_modal_btn_secondary.pressed.connect(func(): _play_selected_card("creature"))
	act_row.add_child(_modal_btn_secondary)


func _on_projection_updated(proj: Dictionary) -> void:
	_board_3d.sync_from_projection(proj)

	var viewer_seat := int(proj.get("viewer_seat", 0))
	var active_seat := int(proj.get("active_seat", 0))
	var phase := str(proj.get("phase", ""))
	var players: Array = proj.get("players", [])
	var cells: Dictionary = proj.get("board_cells", {})
	var pending: Dictionary = proj.get("pending_exploration", {})

	_seat_switcher.clear()
	var active_name := ""
	var viewer_player: Dictionary = {}
	for i in range(players.size()):
		var p: Dictionary = players[i]
		var s_id := int(p.get("seat", i))
		_seat_switcher.add_item("[%s] %s (%d карт)" % [str(p.get("marker", "A")), str(p.get("name", "")), int(p.get("hand_count", 0))], s_id)
		if s_id == viewer_seat:
			_seat_switcher.select(i)
			viewer_player = p
		if s_id == active_seat:
			active_name = str(p.get("name", ""))

	var human_phase := "Основной ход" if phase == MatchState.PHASE_TURN_MAIN else ("Окно реакций боя" if phase == MatchState.PHASE_COMBAT_REACTION else "Итоги")
	_phase_badge_lbl.text = "Ходит: %s   •   Этап: %s" % [active_name, human_phase]

	if not viewer_player.is_empty():
		var ck := str(viewer_player.get("cell_key", "0,0"))
		var room_title := str(cells.get(ck, {}).get("title", "Вход"))
		_val_level_lbl.text = "Уровень %d" % int(viewer_player.get("level", 1))
		_val_hp_lbl.text = "ОЗ %d / %d" % [int(viewer_player.get("health", 4)), int(viewer_player.get("max_health", 4))]
		_val_mp_lbl.text = "ОД: %d" % int(viewer_player.get("move_points", 3))
		_val_gold_lbl.text = "Золото: %d" % int(viewer_player.get("gold", 0))
		_val_room_lbl.text = "%s (%s)" % [room_title, ck]

	var is_my_turn := (viewer_seat == active_seat and phase == MatchState.PHASE_TURN_MAIN)
	var has_pending := not pending.is_empty()
	var mp := int(viewer_player.get("move_points", 0))
	var v_lvl := int(viewer_player.get("level", 1))
	var v_gold := int(viewer_player.get("gold", 0))
	var v_ck := str(viewer_player.get("cell_key", "0,0"))
	var searched_here := bool(viewer_player.get("searched_here", false))

	_seat_switcher.disabled = AppSession.is_online_session()
	_search_btn.disabled = (not is_my_turn) or has_pending or mp < 1 or v_ck == "0,0" or searched_here
	_sell_level_btn.disabled = (not is_my_turn) or has_pending or v_gold < 1000 or v_lvl >= 9
	_boss_btn.visible = (v_lvl >= 10)
	_boss_btn.disabled = (not is_my_turn) or has_pending or v_ck != "0,0"
	_fight_btn.disabled = (not is_my_turn) or has_pending
	_end_turn_btn.disabled = (not is_my_turn) or has_pending
	_btn_dir_n.disabled = (not is_my_turn) or (mp <= 0 and not has_pending)
	_btn_dir_e.disabled = (not is_my_turn) or (mp <= 0 and not has_pending)
	_btn_dir_s.disabled = (not is_my_turn) or (mp <= 0 and not has_pending)
	_btn_dir_w.disabled = (not is_my_turn) or (mp <= 0 and not has_pending)

	_refresh_tile_inspector(proj)

	if phase == MatchState.PHASE_COMBAT_REACTION:
		_guide_lbl.text = "Идёт бой! Сыграйте алую карту реакции из руки или нажмите «Пас» справа."
	elif has_pending:
		_guide_lbl.text = "Вы открыли комнату «%s»! Нажимайте [R], чтобы вращать её реальный 3D-макет на столе, и кликните ЛКМ (или Enter), чтобы поставить." % str(pending.get("title", ""))
	elif is_my_turn:
		if mp > 0:
			_guide_lbl.text = "Ваш ход (осталось %d ОД): кликните по золотой рамке «Открыть» вокруг комнаты, чтобы вытянуть тайл из стопки, или начните бой." % mp
		else:
			_guide_lbl.text = "Очки движения потрачены (ОД = 0): начните бой с существом в комнате или нажмите «Завершить свой ход»."
	else:
		_guide_lbl.text = "Сейчас ход участника %s. Переключите «Активный обзор» справа сверху для хода за него." % active_name

	var rw: Dictionary = proj.get("reaction_window", {})
	var pending_seats: Array = rw.get("pending_seats", [])
	if phase == MatchState.PHASE_COMBAT_REACTION and not rw.is_empty():
		_mandatory_banner.visible = true
		var waiting_names: Array[String] = []
		for p in players:
			if pending_seats.has(int(p.get("seat", -1))):
				waiting_names.append(str(p.get("name", "")))
		_mandatory_label.text = "ОКНО РЕАКЦИЙ БОЯ — ожидаем ответ (карту или «Пас») от: %s" % ", ".join(waiting_names)

		_combat_panel.visible = true
		var brk: Dictionary = proj.get("combat_breakdown", {})
		if brk.is_empty() and AppSession.engine != null:
			brk = AppSession.engine.compute_combat_breakdown()
		_combat_info_lbl.clear()
		_combat_info_lbl.append_text("Существо «%s»: сила %d (база %d %+d)\n" % [
			str(brk.get("creature_title", "")),
			int(brk.get("creature_total", 0)),
			int(brk.get("creature_base", 0)),
			int(brk.get("creature_mods", 0))
		])
		_combat_info_lbl.append_text("Искатель: сила %d (ур.%d, экип.%+d, карты %+d, комн.%+d)\n" % [
			int(brk.get("player_total", 1)),
			int(brk.get("player_base", 1)),
			int(brk.get("player_permanent_mods", 0)),
			int(brk.get("player_temp_mods", 0)),
			int(brk.get("room_player_mod", 0))
		])
		_combat_info_lbl.append_text("Текущий исход: %s" % ("ПОБЕДА ИСКАТЕЛЯ" if bool(brk.get("player_winning", false)) else "ПЕРЕВЕС МОНСТРА"))
		_pass_reaction_btn.disabled = not pending_seats.has(viewer_seat)
	else:
		_mandatory_banner.visible = false
		_combat_panel.visible = false

	for ch in _hand_hbox.get_children():
		ch.queue_free()
	for c in proj.get("my_hand", []):
		_hand_hbox.add_child(_create_hand_card_widget(c))

	var eq_lines: Array[String] = []
	for eq in viewer_player.get("equipment", []):
		eq_lines.append("• Надето в слот (%s): «%s»" % [str(eq.get("slot", "")), str(eq.get("title", ""))])
	for mod in proj.get("active_modifiers", []):
		eq_lines.append("• Активный модификатор «%s»: %+d (%s)" % [
			str(mod.get("source_title", "")),
			int(mod.get("delta", 0)),
			_human_duration(str(mod.get("duration", "")))
		])
	_equip_lbl.text = "\n".join(eq_lines) if not eq_lines.is_empty() else "Пока нет надетого снаряжения. Выберите золотую карту предмета в руке, чтобы экипировать её."

	var counts: Dictionary = proj.get("deck_counts", {})
	var disc_titles: Array[String] = []
	for d in proj.get("discard_public", []):
		disc_titles.append(str(d.get("title", "")))
	_discard_lbl.text = "Запас закрытых комнат: %d   |   Колода тактики: %d   |   Колода трофеев: %d   |   Существа: %d\nОткрытый сброс (%d): %s" % [
		int(proj.get("unrevealed_tiles_remaining", 0)),
		int(counts.get("tactic", 0)),
		int(counts.get("loot", 0)),
		int(counts.get("encounter", 0)),
		int(counts.get("discard", 0)),
		(", ".join(disc_titles) if not disc_titles.is_empty() else "пока пуст")
	]

	_journal_box.clear()
	for line in proj.get("journal", []):
		_journal_box.append_text("• " + str(line) + "\n")


func _refresh_tile_inspector(proj: Dictionary) -> void:
	var pending: Dictionary = proj.get("pending_exploration", {})
	if pending.is_empty():
		_tile_inspector_panel.visible = false
		return

	_tile_inspector_panel.visible = true
	_tile_insp_title_lbl.text = "«%s» (поворот %d°)" % [str(pending.get("title", "")), _explore_rotation_deg]
	_tile_insp_rules_lbl.text = "Правило комнаты: " + str(pending.get("rules_text", "Без особых эффектов."))

	var def_links: Dictionary = pending.get("default_links", {})
	var rot_links := RulesEngine._rotate_links(def_links, _explore_rotation_deg)
	_tile_insp_exits_lbl.text = "Проходы при %d°: С:%s | В:%s | Ю:%s | З:%s" % [
		_explore_rotation_deg,
		_short_link_name(str(rot_links.get("N", ""))),
		_short_link_name(str(rot_links.get("E", ""))),
		_short_link_name(str(rot_links.get("S", ""))),
		_short_link_name(str(rot_links.get("W", "")))
	]

	var legal := _board_3d.is_pending_orientation_legal(_explore_rotation_deg)
	if legal:
		_tile_insp_status_lbl.text = "✓ Двери совпадают — можно ставить!"
		_tile_insp_status_lbl.modulate = Color(0.50, 0.96, 0.68)
		_tile_insp_place_btn.disabled = false
	else:
		_tile_insp_status_lbl.text = "✕ Глухая стена перекрывает вход! Нажмите [R]."
		_tile_insp_status_lbl.modulate = Color(1.0, 0.56, 0.54)
		_tile_insp_place_btn.disabled = true


func _create_hand_card_widget(c: Dictionary) -> PanelContainer:
	var win := str(c.get("window", ""))
	var badge_info := _human_window_badge(win)

	var card_panel := PanelContainer.new()
	card_panel.custom_minimum_size = Vector2(268, 162)

	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.19, 0.14, 0.11, 0.98)
	sb.border_color = badge_info.color
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(10)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	card_panel.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 5)
	card_panel.add_child(vb)

	var hdr_hb := HBoxContainer.new()
	hdr_hb.add_theme_constant_override("separation", 6)
	vb.add_child(hdr_hb)

	var ic := TextureRect.new()
	ic.texture = UiIcons.get_icon(badge_info.icon)
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.custom_minimum_size = Vector2(15, 15)
	hdr_hb.add_child(ic)

	var tag := Label.new()
	tag.text = badge_info.label
	tag.add_theme_font_size_override("font_size", 11)
	tag.modulate = badge_info.color
	hdr_hb.add_child(tag)

	var title := Label.new()
	title.text = str(c.get("title", ""))
	title.add_theme_font_size_override("font_size", 16)
	title.modulate = Color(0.99, 0.93, 0.78)
	vb.add_child(title)

	var desc := Label.new()
	desc.text = str(c.get("rules_text", ""))
	desc.add_theme_font_size_override("font_size", 12)
	desc.modulate = Color(0.88, 0.85, 0.79)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(desc)

	var open_btn := Button.new()
	open_btn.text = "Открыть / Применить"
	open_btn.custom_minimum_size.y = 30
	open_btn.pressed.connect(func():
		if AppSession.audio_fx != null:
			AppSession.audio_fx.play_ui("card_pick")
		_selected_card = c
		_card_flipped_back = false
		_refresh_card_modal()
		_card_modal.visible = true
	)
	vb.add_child(open_btn)

	return card_panel


func _refresh_card_modal() -> void:
	if _selected_card.is_empty():
		_card_modal.visible = false
		return
	var win := str(_selected_card.get("window", ""))
	var badge := _human_window_badge(win)
	_modal_icon_rect.texture = UiIcons.get_icon(badge.icon)

	if _card_flipped_back:
		_modal_tag_lbl.text = "Личный осмотр рубашки (скрыто от соперников)"
		_modal_tag_lbl.modulate = Color(0.76, 0.84, 0.96)
		_modal_title_lbl.text = "Рубашка колоды «%s»" % str(_selected_card.get("deck", "")).to_upper()
		_modal_body_lbl.text = "Осмотр и переворот карты в вашей руке локальны — другие участники за столом не видят её лицо."
		_modal_btn_primary.visible = false
		_modal_btn_secondary.visible = false
		return

	_modal_tag_lbl.text = badge.label
	_modal_tag_lbl.modulate = badge.color
	_modal_title_lbl.text = str(_selected_card.get("title", ""))
	_modal_body_lbl.text = str(_selected_card.get("rules_text", ""))

	if win == "EQUIP_MAIN":
		_modal_btn_primary.visible = true
		_modal_btn_primary.text = "Экипировать предмет"
		_modal_btn_primary.icon = UiIcons.get_icon("shield")
		_modal_btn_secondary.visible = true
		_modal_btn_secondary.text = "Продать за золото"
		_modal_btn_secondary.icon = UiIcons.get_icon("coin")
	elif win == "COMBAT_REACTION":
		_modal_btn_primary.visible = true
		_modal_btn_primary.text = "На искателя"
		_modal_btn_primary.icon = UiIcons.get_icon("shield")
		_modal_btn_secondary.visible = true
		_modal_btn_secondary.text = "На существо"
		_modal_btn_secondary.icon = UiIcons.get_icon("swords")
	else:
		_modal_btn_primary.visible = true
		_modal_btn_primary.text = "Разыграть карту"
		_modal_btn_primary.icon = UiIcons.get_icon("cards")
		_modal_btn_secondary.visible = false


func _play_selected_card(target_side: String) -> void:
	if _selected_card.is_empty():
		return
	var win := str(_selected_card.get("window", ""))
	var inst_id := str(_selected_card.get("instance_id", ""))
	var res: Dictionary
	if win == "EQUIP_MAIN" and target_side == "creature":
		res = AppSession.dispatch_player_command("SELL_ITEMS_FOR_LEVEL", {"instance_ids": [inst_id]})
	else:
		res = AppSession.dispatch_player_command("PLAY_CARD", {
			"instance_id": inst_id,
			"target_side": target_side
		})
	if bool(res.get("ok", false)):
		_selected_card = {}
		_card_modal.visible = false


func _rotate_ghost_90() -> void:
	if AppSession.audio_fx != null:
		AppSession.audio_fx.play_ui("ui_click")
	_explore_rotation_deg = (_explore_rotation_deg + 90) % 360
	_rot_btn.text = "%d° [R]" % _explore_rotation_deg
	_board_3d.set_ghost_rotation(_explore_rotation_deg)
	_refresh_tile_inspector(AppSession.get_current_projection())


func _focus_my_pawn() -> void:
	var proj := AppSession.get_current_projection()
	for p in proj.get("players", []):
		if int(p.get("seat", -1)) == int(proj.get("viewer_seat", 0)):
			_board_3d.focus_cell(str(p.get("cell_key", "0,0")))
			break


static func _get_viewer_mp(proj: Dictionary) -> int:
	var viewer_seat := int(proj.get("viewer_seat", 0))
	for p in proj.get("players", []):
		if int(p.get("seat", -1)) == viewer_seat:
			return int(p.get("move_points", 0))
	return 0


static func _short_link_name(lid: String) -> String:
	match lid:
		"link_open_arch": return "Арка"
		"link_wooden_door": return "Дверь"
		"link_rubble_gap": return "Пролом(2)"
		_: return "СТЕНА"


static func _icon_btn(caption: String, icon_key: String) -> Button:
	var b := Button.new()
	b.text = caption
	var tex := UiIcons.get_icon(icon_key)
	if tex != null:
		b.icon = tex
		b.expand_icon = true
	return b


static func _header_with_icon(icon_key: String, caption: String) -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 7)
	var ic := TextureRect.new()
	ic.texture = UiIcons.get_icon(icon_key)
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.custom_minimum_size = Vector2(18, 18)
	hb.add_child(ic)

	var l := Label.new()
	l.text = caption
	l.add_theme_font_size_override("font_size", 15)
	l.modulate = Color(0.96, 0.84, 0.54)
	hb.add_child(l)
	return hb


static func _add_stat_pill(parent: HBoxContainer, icon_key: String, initial_text: String, tint: Color) -> Label:
	var pill := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.21, 0.16, 0.13, 0.95)
	sb.border_color = Color(tint.r, tint.g, tint.b, 0.45)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(14)
	sb.content_margin_left = 10
	sb.content_margin_right = 12
	sb.content_margin_top = 3
	sb.content_margin_bottom = 3
	pill.add_theme_stylebox_override("panel", sb)
	parent.add_child(pill)

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 6)
	pill.add_child(hb)

	var ic := TextureRect.new()
	ic.texture = UiIcons.get_icon(icon_key)
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.custom_minimum_size = Vector2(16, 16)
	hb.add_child(ic)

	var lbl := Label.new()
	lbl.text = initial_text
	lbl.modulate = tint
	lbl.add_theme_font_size_override("font_size", 14)
	hb.add_child(lbl)
	return lbl


static func _human_dir(d: String) -> String:
	match d:
		"N": return "Север"
		"E": return "Восток"
		"S": return "Юг"
		"W": return "Запад"
		_: return d


static func _human_window_badge(win: String) -> Dictionary:
	match win:
		"EQUIP_MAIN":
			return {"label": "СНАРЯЖЕНИЕ (в свой ход)", "color": Color(0.95, 0.76, 0.30), "icon": "shield"}
		"COMBAT_REACTION":
			return {"label": "БОЕВАЯ РЕАКЦИЯ (в окне боя)", "color": Color(0.95, 0.44, 0.42), "icon": "swords"}
		"TURN_MAIN":
			return {"label": "ТАКТИКА (в свой ход)", "color": Color(0.42, 0.86, 0.78), "icon": "compass"}
		_:
			return {"label": "КАРТА", "color": Color(0.82, 0.78, 0.72), "icon": "cards"}


static func _human_duration(dur: String) -> String:
	match dur:
		"WHILE_EQUIPPED": return "пока надето"
		"UNTIL_END_OF_COMBAT": return "до конца боя"
		"UNTIL_LEAVE_ROOM": return "пока в комнате"
		"UNTIL_END_OF_TURN": return "до конца хода"
		_: return "мгновенно"
