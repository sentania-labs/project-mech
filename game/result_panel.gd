class_name ResultPanel
extends PanelContainer
## Plain end-of-battle panel: who won, battle time, survivors.

var title: Label
var details: Label


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.07, 0.09, 0.94)
	style.border_color = Color(0.75, 0.78, 0.82, 0.9)
	style.set_border_width_all(2)
	style.set_corner_radius_all(4)
	style.content_margin_left = 28
	style.content_margin_right = 28
	style.content_margin_top = 18
	style.content_margin_bottom = 18
	add_theme_stylebox_override("panel", style)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	add_child(box)
	title = Label.new()
	title.add_theme_font_size_override("font_size", 34)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	details = Label.new()
	details.add_theme_font_size_override("font_size", 17)
	details.add_theme_color_override("font_color", Color(0.86, 0.89, 0.92))
	box.add_child(details)


static func side_name(side: int) -> String:
	return "Side one" if side == 1 else "Side two"


func show_result(result: Dictionary, player_side: int, auto: bool) -> void:
	var winner := int(result.winner)
	if winner == 0:
		title.text = "DRAW"
		title.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
	else:
		var head := "%s wins" % side_name(winner)
		if not auto:
			head = ("VICTORY - " if winner == player_side else "DEFEAT - ") + head
		title.text = head
		title.add_theme_color_override("font_color", MechDisplay.SIDE_COLOURS[winner])
	var t := float(result.time)
	var lines: Array[String] = ["Battle time %d:%02d  (%s)" % [int(t) / 60, int(t) % 60, result.reason], "", "Survivors:"]
	var survivors: Array = result.get("survivors", [])
	if survivors.is_empty():
		lines.append("  none")
	for s in survivors:
		lines.append("  %s - %s (%s)" % [side_name(int(s.side)), s.name, s["class"]])
	if not auto:
		lines.append("")
		lines.append("Enter: play again    Esc: quit")
	details.text = "\n".join(lines)
	visible = true
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BOTH
	_centre()


## Its size settles a frame after the text changes; keep it centred.
func _process(_delta: float) -> void:
	if visible:
		_centre()


func _centre() -> void:
	reset_size()
	var area := (get_parent() as Control).size if get_parent() is Control else get_viewport_rect().size
	position = ((area - size) * 0.5 - Vector2(0.0, 60.0)).max(Vector2.ZERO)
