extends Control

var _screen_container: Control
var _toast_panel: PanelContainer
var _toast_label: Label
var _toast_timer: Timer

var _screens: Dictionary = {}


func _ready() -> void:
	_apply_base_theme()

	var bg := ColorRect.new()
	bg.color = Color(0.12, 0.09, 0.07)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	_screen_container = Control.new()
	_screen_container.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_screen_container)

	_setup_toast()

	_register_screen(AppSession.SCREEN_MAIN_MENU, preload("res://src/ui/screens/main_menu_screen.gd").new())
	_register_screen(AppSession.SCREEN_HUB, preload("res://src/ui/screens/hub_screen.gd").new())
	_register_screen(AppSession.SCREEN_LOBBY, preload("res://src/ui/screens/lobby_screen.gd").new())
	_register_screen(AppSession.SCREEN_TABLE, preload("res://src/ui/screens/table_screen.gd").new())
	_register_screen(AppSession.SCREEN_SUMMARY, preload("res://src/ui/screens/summary_screen.gd").new())
	_register_screen(AppSession.SCREEN_HELP, preload("res://src/ui/screens/help_screen.gd").new())
	_register_screen(AppSession.SCREEN_SETTINGS, preload("res://src/ui/screens/settings_screen.gd").new())

	AppSession.screen_changed.connect(_on_screen_changed)
	AppSession.status_toast.connect(_on_status_toast)

	_on_screen_changed(AppSession.current_screen)


func _register_screen(key: String, node: Control) -> void:
	node.set_anchors_preset(Control.PRESET_FULL_RECT)
	node.visible = false
	_screen_container.add_child(node)
	_screens[key] = node


func _on_screen_changed(screen_name: String) -> void:
	for k in _screens.keys():
		var scr: Control = _screens[k]
		var active: bool = (str(k) == screen_name)
		scr.visible = active
		if active and scr.has_method("on_screen_activated"):
			scr.call("on_screen_activated")


func _setup_toast() -> void:
	_toast_panel = PanelContainer.new()
	_toast_panel.visible = false
	_toast_panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_toast_panel.offset_left = -290
	_toast_panel.offset_right = 290
	_toast_panel.offset_top = -246
	_toast_panel.offset_bottom = -202
	add_child(_toast_panel)

	_toast_label = Label.new()
	_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_toast_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_toast_panel.add_child(_toast_label)

	_toast_timer = Timer.new()
	_toast_timer.one_shot = true
	_toast_timer.wait_time = 4.0
	_toast_timer.timeout.connect(func(): _toast_panel.visible = false)
	add_child(_toast_timer)


func _on_status_toast(message: String, is_error: bool) -> void:
	_toast_label.text = ("⚠ " if is_error else "✓ ") + message
	_toast_label.modulate = Color(1.0, 0.72, 0.66) if is_error else Color(0.76, 0.98, 0.80)
	_toast_panel.visible = true
	_toast_timer.start()


func _apply_base_theme() -> void:
	var th := Theme.new()
	th.set_constant("icon_max_width", "Button", 18)
	th.set_constant("h_separation", "Button", 8)
	th.set_constant("icon_max_width", "TabContainer", 18)

	var panel_sb := StyleBoxFlat.new()
	panel_sb.bg_color = Color(0.14, 0.105, 0.085, 0.94)
	panel_sb.border_color = Color(0.70, 0.53, 0.32, 0.92)
	panel_sb.set_border_width_all(2)
	panel_sb.set_corner_radius_all(10)
	panel_sb.set_content_margin_all(11)
	panel_sb.shadow_color = Color(0.0, 0.0, 0.0, 0.42)
	panel_sb.shadow_size = 7
	th.set_stylebox("panel", "PanelContainer", panel_sb)

	var tab_panel := StyleBoxFlat.new()
	tab_panel.bg_color = Color(0.16, 0.12, 0.095, 0.96)
	tab_panel.border_color = Color(0.62, 0.46, 0.28, 0.85)
	tab_panel.set_border_width_all(1)
	tab_panel.set_corner_radius_all(8)
	tab_panel.set_content_margin_all(8)
	th.set_stylebox("panel", "TabContainer", tab_panel)

	var tab_sel := StyleBoxFlat.new()
	tab_sel.bg_color = Color(0.28, 0.20, 0.14)
	tab_sel.border_color = Color(0.92, 0.72, 0.36)
	tab_sel.border_width_top = 2
	tab_sel.border_width_left = 1
	tab_sel.border_width_right = 1
	tab_sel.corner_radius_top_left = 7
	tab_sel.corner_radius_top_right = 7
	tab_sel.content_margin_left = 14
	tab_sel.content_margin_right = 14
	tab_sel.content_margin_top = 6
	tab_sel.content_margin_bottom = 6
	th.set_stylebox("tab_selected", "TabContainer", tab_sel)

	var tab_unsel := tab_sel.duplicate()
	tab_unsel.bg_color = Color(0.17, 0.13, 0.10, 0.85)
	tab_unsel.border_color = Color(0.46, 0.35, 0.22, 0.6)
	tab_unsel.border_width_top = 1
	th.set_stylebox("tab_unselected", "TabContainer", tab_unsel)

	var btn_sb := StyleBoxFlat.new()
	btn_sb.bg_color = Color(0.26, 0.19, 0.15)
	btn_sb.border_color = Color(0.76, 0.58, 0.34)
	btn_sb.set_border_width_all(1)
	btn_sb.set_corner_radius_all(7)
	btn_sb.content_margin_left = 10
	btn_sb.content_margin_right = 10
	btn_sb.content_margin_top = 6
	btn_sb.content_margin_bottom = 6
	th.set_stylebox("normal", "Button", btn_sb)

	var btn_hover := btn_sb.duplicate()
	btn_hover.bg_color = Color(0.37, 0.27, 0.20)
	btn_hover.border_color = Color(0.95, 0.76, 0.42)
	th.set_stylebox("hover", "Button", btn_hover)

	var btn_pressed := btn_sb.duplicate()
	btn_pressed.bg_color = Color(0.20, 0.14, 0.11)
	th.set_stylebox("pressed", "Button", btn_pressed)

	var btn_disabled := btn_sb.duplicate()
	btn_disabled.bg_color = Color(0.17, 0.14, 0.12, 0.65)
	btn_disabled.border_color = Color(0.40, 0.34, 0.28, 0.55)
	th.set_stylebox("disabled", "Button", btn_disabled)

	theme = th
