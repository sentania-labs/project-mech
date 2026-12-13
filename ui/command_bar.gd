class_name CommandBar
extends PanelContainer
## Bottom tactical command bar holding the four squad member cards,
## condition colour key, stop button, and framed "map" placeholder panel.

signal unit_card_selected(unit_id)
signal stop_requested()

const BAR_HEIGHT := 196.0

var cards: Array[UnitCard] = []
var map_panel: PanelContainer = null
var map_label: Label = null
var stop_button: Button = null

var _selection_summary: Label = null


func _init() -> void:
	anchor_left = 0.0
	anchor_right = 1.0
	anchor_top = 1.0
	anchor_bottom = 1.0
	offset_left = 0.0
	offset_right = 0.0
	offset_top = -BAR_HEIGHT
	offset_bottom = 0.0
	custom_minimum_size = Vector2(0.0, BAR_HEIGHT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build_bar()


func _build_bar() -> void:
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.07, 0.08, 0.10, 0.96)
	bg.border_color = Color(0.28, 0.34, 0.40, 1.0)
	bg.border_width_top = 2
	bg.content_margin_left = 8.0
	bg.content_margin_right = 8.0
	bg.content_margin_top = 5.0
	bg.content_margin_bottom = 7.0
	add_theme_stylebox_override("panel", bg)

	var outer_vbox := VBoxContainer.new()
	outer_vbox.add_theme_constant_override("separation", 5)
	outer_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(outer_vbox)

	# Top utility strip: squad selection status + stop button + paper-doll colour legend.
	var strip := HBoxContainer.new()
	strip.add_theme_constant_override("separation", 10)
	outer_vbox.add_child(strip)

	var title := Label.new()
	title.text = "SQUAD COMMAND"
	title.add_theme_font_size_override("font_size", 11)
	title.add_theme_color_override("font_color", Color(0.78, 0.84, 0.90))
	strip.add_child(title)

	_selection_summary = Label.new()
	_selection_summary.text = "0 selected"
	_selection_summary.add_theme_font_size_override("font_size", 11)
	_selection_summary.add_theme_color_override("font_color", Color(0.46, 0.90, 0.78))
	strip.add_child(_selection_summary)

	stop_button = Button.new()
	stop_button.text = "HALT [S]"
	stop_button.focus_mode = Control.FOCUS_NONE
	stop_button.add_theme_font_size_override("font_size", 10)
	var btn_style := StyleBoxFlat.new()
	btn_style.bg_color = Color(0.24, 0.16, 0.14, 1.0)
	btn_style.border_color = Color(0.66, 0.36, 0.28, 1.0)
	btn_style.set_border_width_all(1)
	btn_style.set_corner_radius_all(2)
	btn_style.content_margin_left = 8.0
	btn_style.content_margin_right = 8.0
	btn_style.content_margin_top = 1.0
	btn_style.content_margin_bottom = 1.0
	stop_button.add_theme_stylebox_override("normal", btn_style)
	var btn_hover := btn_style.duplicate()
	btn_hover.bg_color = Color(0.34, 0.20, 0.18, 1.0)
	stop_button.add_theme_stylebox_override("hover", btn_hover)
	stop_button.add_theme_stylebox_override("pressed", btn_hover)
	stop_button.pressed.connect(func() -> void: stop_requested.emit())
	strip.add_child(stop_button)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	strip.add_child(spacer)

	var legend := HBoxContainer.new()
	legend.add_theme_constant_override("separation", 10)
	strip.add_child(legend)
	_add_legend_item(legend, PaperDoll.fill_color_for(UnitView.LocationCondition.ARMOUR_INTACT), "Armour intact")
	_add_legend_item(legend, PaperDoll.fill_color_for(UnitView.LocationCondition.ARMOUR_GONE), "Armour gone")
	_add_legend_item(legend, PaperDoll.fill_color_for(UnitView.LocationCondition.STRUCTURE_DAMAGED), "Structure damaged")
	_add_legend_item(legend, PaperDoll.border_color_for(UnitView.LocationCondition.DESTROYED), "Destroyed")

	# Main row: 4 squad cards + 1 framed minimap placeholder panel labelled "map".
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer_vbox.add_child(row)

	for i in 4:
		var card := UnitCard.new(i + 1)
		card.size_flags_stretch_ratio = 1.0
		card.card_clicked.connect(func(uid) -> void: unit_card_selected.emit(uid))
		row.add_child(card)
		cards.append(card)

	map_panel = PanelContainer.new()
	map_panel.custom_minimum_size = Vector2(134.0, 0.0)
	map_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	map_panel.size_flags_stretch_ratio = 0.52
	var map_style := StyleBoxFlat.new()
	map_style.bg_color = Color(0.05, 0.07, 0.09, 0.98)
	map_style.border_color = Color(0.28, 0.36, 0.42, 1.0)
	map_style.set_border_width_all(2)
	map_style.set_corner_radius_all(3)
	map_panel.add_theme_stylebox_override("panel", map_style)
	row.add_child(map_panel)

	var map_center := CenterContainer.new()
	map_panel.add_child(map_center)

	map_label = Label.new()
	map_label.text = "map"
	map_label.add_theme_font_size_override("font_size", 13)
	map_label.add_theme_color_override("font_color", Color(0.56, 0.64, 0.72))
	map_center.add_child(map_label)


func _add_legend_item(parent: HBoxContainer, swatch_color: Color, label_text: String) -> void:
	var item := HBoxContainer.new()
	item.add_theme_constant_override("separation", 4)
	parent.add_child(item)

	var center := CenterContainer.new()
	item.add_child(center)

	var swatch := ColorRect.new()
	swatch.custom_minimum_size = Vector2(8.0, 8.0)
	swatch.color = swatch_color
	center.add_child(swatch)

	var lbl := Label.new()
	lbl.text = label_text
	lbl.add_theme_font_size_override("font_size", 10)
	lbl.add_theme_color_override("font_color", Color(0.68, 0.74, 0.80))
	item.add_child(lbl)


func refresh(view: UnitView, selected_ids: Array) -> void:
	var squad_ids: Array = view.get_squad_ids() if view != null else []
	for i in cards.size():
		var uid = squad_ids[i] if i < squad_ids.size() else null
		cards[i].update_from_view(view, uid)
		cards[i].set_selected(uid != null and uid in selected_ids)
	_selection_summary.text = "%d selected" % selected_ids.size()


func get_card_for_unit(uid) -> UnitCard:
	for card in cards:
		if card.unit_id == uid:
			return card
	return null
