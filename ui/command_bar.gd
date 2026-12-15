class_name CommandBar
extends PanelContainer
## Bottom tactical command bar holding the four squad member cards,
## patterned condition legend, halt button, and framed "map" placeholder panel.
## Scales typography and dimensions cleanly across 1280x720 and 1920x1080+.

signal unit_card_selected(unit_id, additive: bool)
## Double-click on a card: select that unit and focus the camera on it.
signal unit_card_focused(unit_id)
signal stop_requested()
## A PACE button was pressed: the pace (SimUnit.Pace) the next move order
## should be given at.
signal pace_requested(pace: int)

## 242, not the old 214: the PACE row under the strip needs its own line
## (sharing the strip crowded the legend and minimap off small windows).
const BASE_BAR_HEIGHT := 242.0

class ConditionSwatch extends Control:
	var condition := UnitView.LocationCondition.ARMOUR_INTACT
	var ui_scale := 1.0

	func _init(cond: UnitView.LocationCondition) -> void:
		condition = cond
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		apply_scale(1.0)

	func apply_scale(scale_factor: float) -> void:
		ui_scale = clampf(scale_factor, 1.0, 2.5)
		var side := roundf(13.0 * ui_scale)
		custom_minimum_size = Vector2(side, side)
		queue_redraw()

	func _draw() -> void:
		PaperDoll.draw_condition_swatch(self, Rect2(Vector2.ZERO, size), condition, ui_scale)


var cards: Array[UnitCard] = []
var map_panel: PanelContainer = null
var map_label: Label = null
var stop_button: Button = null
var speed_label: Label = null
## The three PACE buttons in order: walking [T], running [R], own speed [F].
## Each carries its pace in meta "pace"; the buttons sit on their own row so
## they never widen the strip above. With one unit selected the third hides
## and the first two read as Walking / Running, but keep the together paces.
var pace_buttons: Array[Button] = []
var ui_scale := 1.0

var _bg_style: StyleBoxFlat = null
var _outer_vbox: VBoxContainer = null
var _strip_hbox: HBoxContainer = null
var _pace_hbox: HBoxContainer = null
var _cards_row: HBoxContainer = null
var _title_label: Label = null
var _pace_title_label: Label = null
var _selection_summary: Label = null
var _last_order_label: Label = null
var _legend_hbox: HBoxContainer = null
var _legend_swatches: Array[ConditionSwatch] = []
var _legend_labels: Array[Label] = []
var _pace_normal_style: StyleBoxFlat = null
var _pace_selected_style: StyleBoxFlat = null


func _init() -> void:
	anchor_left = 0.0
	anchor_right = 1.0
	anchor_top = 1.0
	anchor_bottom = 1.0
	offset_left = 0.0
	offset_right = 0.0
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build_bar()
	apply_viewport_scale(Vector2(1280.0, 720.0))


static func scale_for_viewport(viewport_size: Vector2) -> float:
	if viewport_size.x <= 0.0 or viewport_size.y <= 0.0:
		return 1.0
	return clampf(minf(viewport_size.x / 1280.0, viewport_size.y / 720.0), 1.0, 2.5)


func get_current_bar_height(viewport_size: Vector2) -> float:
	return roundf(BASE_BAR_HEIGHT * scale_for_viewport(viewport_size))


func _build_bar() -> void:
	_bg_style = StyleBoxFlat.new()
	_bg_style.bg_color = Color(0.07, 0.08, 0.10, 0.97)
	_bg_style.border_color = Color(0.28, 0.34, 0.40, 1.0)
	_bg_style.border_width_top = 2
	add_theme_stylebox_override("panel", _bg_style)

	_outer_vbox = VBoxContainer.new()
	_outer_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_outer_vbox)

	# Top utility strip: squad selection status + HALT [X] button + patterned paper-doll legend.
	_strip_hbox = HBoxContainer.new()
	_outer_vbox.add_child(_strip_hbox)

	_title_label = Label.new()
	_title_label.text = "SQUAD COMMAND"
	_title_label.add_theme_color_override("font_color", Color(0.80, 0.86, 0.92))
	_strip_hbox.add_child(_title_label)

	_selection_summary = Label.new()
	_selection_summary.text = "0 selected"
	_selection_summary.add_theme_color_override("font_color", Color(0.46, 0.94, 0.84))
	_strip_hbox.add_child(_selection_summary)

	stop_button = Button.new()
	stop_button.text = "HALT [X]"
	stop_button.focus_mode = Control.FOCUS_NONE
	var btn_style := StyleBoxFlat.new()
	btn_style.bg_color = Color(0.26, 0.16, 0.14, 1.0)
	btn_style.border_color = Color(0.72, 0.40, 0.30, 1.0)
	btn_style.set_border_width_all(1)
	btn_style.set_corner_radius_all(2)
	btn_style.content_margin_left = 8.0
	btn_style.content_margin_right = 8.0
	btn_style.content_margin_top = 1.0
	btn_style.content_margin_bottom = 1.0
	stop_button.add_theme_stylebox_override("normal", btn_style)
	var btn_hover := btn_style.duplicate()
	btn_hover.bg_color = Color(0.36, 0.22, 0.18, 1.0)
	stop_button.add_theme_stylebox_override("hover", btn_hover)
	stop_button.add_theme_stylebox_override("pressed", btn_hover)
	stop_button.pressed.connect(func() -> void: stop_requested.emit())
	_strip_hbox.add_child(stop_button)

	# Current game speed (set by the host; hidden until the host sets it).
	speed_label = Label.new()
	speed_label.text = ""
	speed_label.visible = false
	speed_label.add_theme_color_override("font_color", Color(0.64, 0.84, 0.96))
	_strip_hbox.add_child(speed_label)

	_last_order_label = Label.new()
	_last_order_label.text = ""
	_last_order_label.add_theme_color_override("font_color", Color(0.94, 0.82, 0.42))
	_strip_hbox.add_child(_last_order_label)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_strip_hbox.add_child(spacer)

	_legend_hbox = HBoxContainer.new()
	_strip_hbox.add_child(_legend_hbox)
	_add_legend_item(UnitView.LocationCondition.ARMOUR_INTACT, "Armour intact")
	_add_legend_item(UnitView.LocationCondition.ARMOUR_GONE, "Armour gone")
	_add_legend_item(UnitView.LocationCondition.STRUCTURE_DAMAGED, "Structure dmg")
	_add_legend_item(UnitView.LocationCondition.DESTROYED, "Destroyed")

	# PACE row: the pace the next move order is given at (keys T / R / F or
	# these buttons). With one unit selected only Walking and Running show.
	# On its own row under the strip: the three buttons together are wide
	# enough to crowd the legend and the minimap off the strip at small
	# windows, so the strip keeps today's width and the row cannot widen it.
	_pace_hbox = HBoxContainer.new()
	_outer_vbox.add_child(_pace_hbox)

	_pace_title_label = Label.new()
	_pace_title_label.text = "PACE"
	_pace_title_label.add_theme_color_override("font_color", Color(0.72, 0.78, 0.84))
	_pace_hbox.add_child(_pace_title_label)

	_pace_normal_style = StyleBoxFlat.new()
	_pace_normal_style.bg_color = Color(0.16, 0.19, 0.23, 1.0)
	_pace_normal_style.border_color = Color(0.36, 0.46, 0.54, 1.0)
	_pace_normal_style.set_border_width_all(1)
	_pace_normal_style.set_corner_radius_all(2)
	_pace_normal_style.content_margin_left = 8.0
	_pace_normal_style.content_margin_right = 8.0
	_pace_normal_style.content_margin_top = 1.0
	_pace_normal_style.content_margin_bottom = 1.0
	# The current choice stands out the same way a selected unit card does.
	_pace_selected_style = _pace_normal_style.duplicate()
	_pace_selected_style.bg_color = Color(0.13, 0.18, 0.22, 0.99)
	_pace_selected_style.border_color = Color(0.28, 0.92, 0.86, 1.0)
	_pace_selected_style.set_border_width_all(3)
	for i in 3:
		var pb := Button.new()
		pb.focus_mode = Control.FOCUS_NONE
		pb.text = ["Together, walking [T]", "Together, running [R]", "Own speed [F]"][i]
		pb.set_meta("pace", [SimUnit.Pace.TOGETHER_WALK, SimUnit.Pace.TOGETHER_RUN, SimUnit.Pace.OWN][i])
		pb.pressed.connect(func() -> void: pace_requested.emit(int(pb.get_meta("pace"))))
		_pace_hbox.add_child(pb)
		pace_buttons.append(pb)
		_apply_pace_button_style(pb, false)

	# Main row: 4 squad cards + 1 framed minimap placeholder panel labelled "map".
	_cards_row = HBoxContainer.new()
	_cards_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_outer_vbox.add_child(_cards_row)

	for i in 4:
		var card := UnitCard.new(i + 1)
		card.size_flags_stretch_ratio = 1.0
		card.card_clicked.connect(func(uid, additive: bool) -> void: unit_card_selected.emit(uid, additive))
		card.card_focused.connect(func(uid) -> void: unit_card_focused.emit(uid))
		_cards_row.add_child(card)
		cards.append(card)

	map_panel = PanelContainer.new()
	map_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	map_panel.size_flags_stretch_ratio = 0.28
	var map_style := StyleBoxFlat.new()
	map_style.bg_color = Color(0.05, 0.07, 0.09, 0.98)
	map_style.border_color = Color(0.28, 0.36, 0.42, 1.0)
	map_style.set_border_width_all(2)
	map_style.set_corner_radius_all(3)
	map_panel.add_theme_stylebox_override("panel", map_style)
	_cards_row.add_child(map_panel)

	var map_center := CenterContainer.new()
	map_panel.add_child(map_center)

	map_label = Label.new()
	map_label.text = "map"
	map_label.add_theme_color_override("font_color", Color(0.66, 0.74, 0.82))
	map_center.add_child(map_label)


func _add_legend_item(cond: UnitView.LocationCondition, label_text: String) -> void:
	var item := HBoxContainer.new()
	item.add_theme_constant_override("separation", 5)
	_legend_hbox.add_child(item)

	var center := CenterContainer.new()
	item.add_child(center)

	var swatch := ConditionSwatch.new(cond)
	center.add_child(swatch)
	_legend_swatches.append(swatch)

	var lbl := Label.new()
	lbl.text = label_text
	lbl.add_theme_color_override("font_color", Color(0.76, 0.82, 0.88))
	item.add_child(lbl)
	_legend_labels.append(lbl)


func apply_viewport_scale(viewport_size: Vector2) -> void:
	var next_scale := scale_for_viewport(viewport_size)
	var bar_h := roundf(BASE_BAR_HEIGHT * next_scale)
	if absf(ui_scale - next_scale) < 1e-3 and absf(offset_top + bar_h) < 0.5:
		return
	ui_scale = next_scale

	offset_top = -bar_h
	offset_bottom = 0.0
	custom_minimum_size = Vector2(0.0, bar_h)

	_bg_style.content_margin_left = roundf(6.0 * ui_scale)
	_bg_style.content_margin_right = roundf(6.0 * ui_scale)
	_bg_style.content_margin_top = roundf(5.0 * ui_scale)
	_bg_style.content_margin_bottom = roundf(6.0 * ui_scale)

	_outer_vbox.add_theme_constant_override("separation", roundi(5.0 * ui_scale))
	_strip_hbox.add_theme_constant_override("separation", roundi(9.0 * ui_scale))
	_pace_hbox.add_theme_constant_override("separation", roundi(9.0 * ui_scale))
	_legend_hbox.add_theme_constant_override("separation", roundi(9.0 * ui_scale))
	_cards_row.add_theme_constant_override("separation", roundi(5.0 * ui_scale))

	var px_12 := maxi(12, roundi(12.0 * ui_scale))
	var px_14 := maxi(14, roundi(14.0 * ui_scale))

	_title_label.add_theme_font_size_override("font_size", px_12)
	_pace_title_label.add_theme_font_size_override("font_size", px_12)
	for pb in pace_buttons:
		pb.add_theme_font_size_override("font_size", px_12)
	_selection_summary.add_theme_font_size_override("font_size", px_12)
	stop_button.add_theme_font_size_override("font_size", px_12)
	speed_label.add_theme_font_size_override("font_size", px_12)
	_last_order_label.add_theme_font_size_override("font_size", px_12)
	map_label.add_theme_font_size_override("font_size", px_14)
	map_panel.custom_minimum_size = Vector2(roundf(78.0 * ui_scale), 0.0)

	for lbl in _legend_labels:
		lbl.add_theme_font_size_override("font_size", px_12)

	for lbl in _legend_labels:
		lbl.add_theme_font_size_override("font_size", px_12)
	for card in cards:
		card.apply_scale(ui_scale)


func set_last_order_text(text: String) -> void:
	if _last_order_label != null:
		_last_order_label.text = text


func _apply_pace_button_style(b: Button, selected: bool) -> void:
	var st := _pace_selected_style if selected else _pace_normal_style
	b.add_theme_stylebox_override("normal", st)
	var hov := st.duplicate()
	hov.bg_color = Color(hov.bg_color.r + 0.08, hov.bg_color.g + 0.08, hov.bg_color.b + 0.08, hov.bg_color.a)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("pressed", hov)
	b.add_theme_stylebox_override("focus", hov)


## Show the pace row for the current selection: highlight `pace`, the current
## choice; with one unit selected the third button hides and the first two
## read as Walking / Running but keep the together paces they store, so the
## next group order uses what the button says. A stored own speed reads as
## Running for one unit, whose run speed is its own. With no selection all
## are disabled. Called every refresh; does nothing when nothing changed.
var _pace_shown := {"pace": -99, "single": false, "has": false}


func set_pace_selection(pace: int, single: bool, has_selection: bool) -> void:
	if pace_buttons.is_empty():
		return
	if _pace_shown["pace"] == pace and _pace_shown["single"] == single and _pace_shown["has"] == has_selection:
		return
	_pace_shown = {"pace": pace, "single": single, "has": has_selection}
	pace_buttons[2].visible = not single
	var texts := ["Together, walking [T]", "Together, running [R]", "Own speed [F]"]
	if single:
		texts = ["Walking [T]", "Running [R]", "Own speed [F]"]
	for i in pace_buttons.size():
		var b := pace_buttons[i]
		var bp: int = int(b.get_meta("pace"))
		b.text = texts[i]
		# Highlighted when it stores the current pace; for one unit the
		# running button also stands in for a stored own speed.
		var selected: bool = bp == pace or (single and i == 1 and pace == SimUnit.Pace.OWN)
		_apply_pace_button_style(b, selected)
		b.disabled = not has_selection


func get_last_order_text() -> String:
	return _last_order_label.text if _last_order_label != null else ""


func get_speed_text() -> String:
	return speed_label.text if speed_label != null else ""


## Show the current battle speed in the strip (e.g. "SPEED x0.5", "PAUSED").
## Hidden until the host sets it, so scenes without a battle clock stay clean.
func set_speed_text(text: String) -> void:
	if speed_label == null:
		return
	speed_label.text = text
	speed_label.visible = not text.is_empty()
	# Off-nominal speeds stand out from the grey strip: amber at half,
	# orange at double, plain blue at normal.
	if text.contains("x0.5"):
		speed_label.add_theme_color_override("font_color", Color(0.95, 0.75, 0.35))
	elif text.contains("x2.0"):
		speed_label.add_theme_color_override("font_color", Color(0.98, 0.62, 0.30))
	else:
		speed_label.add_theme_color_override("font_color", Color(0.64, 0.84, 0.96))


func refresh(view: UnitView, selected_ids: Array) -> void:
	var squad_ids: Array = view.get_squad_ids() if view != null else []
	for i in cards.size():
		var uid = squad_ids[i] if i < squad_ids.size() else null
		cards[i].set_selected(uid != null and uid in selected_ids)
		cards[i].update_from_view(view, uid)
	_selection_summary.text = "%d selected" % selected_ids.size()
	if stop_button != null:
		stop_button.disabled = selected_ids.is_empty()


func get_card_for_unit(uid) -> UnitCard:
	for card in cards:
		if card.unit_id == uid:
			return card
	return null


func get_selection_summary_text() -> String:
	return _selection_summary.text
