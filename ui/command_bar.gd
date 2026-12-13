class_name CommandBar
extends PanelContainer
## Bottom tactical command bar holding the four squad member cards,
## patterned condition legend, halt button, and framed "map" placeholder panel.
## Scales typography and dimensions cleanly across 1280x720 and 1920x1080+.

signal unit_card_selected(unit_id, additive: bool)
## Double-click on a card: select that unit and focus the camera on it.
signal unit_card_focused(unit_id)
signal stop_requested()

const BASE_BAR_HEIGHT := 214.0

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
var ui_scale := 1.0

var _bg_style: StyleBoxFlat = null
var _outer_vbox: VBoxContainer = null
var _strip_hbox: HBoxContainer = null
var _cards_row: HBoxContainer = null
var _title_label: Label = null
var _selection_summary: Label = null
var _last_order_label: Label = null
var _legend_hbox: HBoxContainer = null
var _legend_swatches: Array[ConditionSwatch] = []
var _legend_labels: Array[Label] = []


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
	_legend_hbox.add_theme_constant_override("separation", roundi(9.0 * ui_scale))
	_cards_row.add_theme_constant_override("separation", roundi(5.0 * ui_scale))

	var px_12 := maxi(12, roundi(12.0 * ui_scale))
	var px_14 := maxi(14, roundi(14.0 * ui_scale))

	_title_label.add_theme_font_size_override("font_size", px_12)
	_selection_summary.add_theme_font_size_override("font_size", px_12)
	stop_button.add_theme_font_size_override("font_size", px_12)
	speed_label.add_theme_font_size_override("font_size", px_12)
	_last_order_label.add_theme_font_size_override("font_size", px_12)
	map_label.add_theme_font_size_override("font_size", px_14)
	map_panel.custom_minimum_size = Vector2(roundf(78.0 * ui_scale), 0.0)

	for sw in _legend_swatches:
		sw.apply_scale(ui_scale)
	for lbl in _legend_labels:
		lbl.add_theme_font_size_override("font_size", px_12)
	for card in cards:
		card.apply_scale(ui_scale)


func set_last_order_text(text: String) -> void:
	if _last_order_label != null:
		_last_order_label.text = text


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
