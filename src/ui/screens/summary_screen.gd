extends Control

var _outcome_lbl: Label
var _events_box: RichTextLabel


func _ready() -> void:
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(640, 440)
	center.add_child(panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	panel.add_child(vb)

	var title := Label.new()
	title.text = "Итоги партии"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 26)
	vb.add_child(title)

	_outcome_lbl = Label.new()
	_outcome_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_outcome_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_outcome_lbl.modulate = Color(0.95, 0.84, 0.52)
	vb.add_child(_outcome_lbl)

	var note := Label.new()
	note.text = "Скрытые руки и нераскрытые стопки не публикуются автоматически по завершении партии."
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note.modulate = Color(0.75, 0.78, 0.76)
	vb.add_child(note)

	_events_box = RichTextLabel.new()
	_events_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(_events_box)

	var btns := HBoxContainer.new()
	btns.add_theme_constant_override("separation", 12)
	vb.add_child(btns)

	var rematch_btn := Button.new()
	rematch_btn.text = "Повторная партия тем же составом (в Лобби)"
	rematch_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rematch_btn.pressed.connect(func(): AppSession.navigate_to(AppSession.SCREEN_LOBBY))
	btns.add_child(rematch_btn)

	var hub_btn := Button.new()
	hub_btn.text = "Выйти в Хаб"
	hub_btn.pressed.connect(func(): AppSession.navigate_to(AppSession.SCREEN_HUB))
	btns.add_child(hub_btn)


func on_screen_activated() -> void:
	var proj := AppSession.get_current_projection()
	var res: Dictionary = proj.get("match_result", {})
	_outcome_lbl.text = "%s — %s" % [
		str(res.get("outcome", "INTERRUPTED")),
		str(res.get("reason", "Матч прерван."))
	]
	_events_box.clear()
	for line in proj.get("journal", []):
		_events_box.append_text("• " + str(line) + "\n")
