class_name UnitCard
extends PanelContainer
## One squad member's status card in the bottom command bar:
## slot badge, name, weight class, 6-location paper-doll, heat bar, and weapons.

signal card_clicked(unit_id)

class HeatGauge extends Control:
	var fraction := 0.0
	var overheated := false

	func _init() -> void:
		custom_minimum_size = Vector2(60.0, 10.0)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_heat(heat_fraction: float, is_hot_lock: bool = false) -> void:
		var clamped_new := maxf(0.0, heat_fraction)
		if absf(fraction - clamped_new) < 1e-5 and overheated == is_hot_lock:
			return
		fraction = clamped_new
		overheated = is_hot_lock
		queue_redraw()

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_rect(r, Color(0.06, 0.08, 0.10, 0.95), true)
		var clamped := clampf(fraction, 0.0, 1.0)
		if clamped > 0.0:
			var fill_col := Color(0.24, 0.76, 0.64)
			if overheated or fraction >= 0.85:
				fill_col = Color(0.92, 0.24, 0.22)
			elif fraction >= 0.55:
				fill_col = Color(0.94, 0.62, 0.16)
			draw_rect(Rect2(Vector2(1.0, 1.0), Vector2((size.x - 2.0) * clamped, size.y - 2.0)), fill_col, true)
		for tick: float in [0.25, 0.50, 0.75]:
			var tx: float = size.x * tick
			draw_line(Vector2(tx, 1.0), Vector2(tx, size.y - 1.0), Color(0.18, 0.22, 0.27, 0.85), 1.0)
		draw_rect(r, Color(0.24, 0.30, 0.36, 0.95), false, 1.0)


var slot_number := 1
var unit_id = null
var is_selected := false

var paper_doll: PaperDoll = null
var heat_gauge: HeatGauge = null

var _slot_label: Label = null
var _name_label: Label = null
var _class_label: Label = null
var _heat_value_label: Label = null
var _weapons_box: VBoxContainer = null
var _weapon_snapshots: Array[Dictionary] = []

var _normal_style: StyleBoxFlat = null
var _selected_style: StyleBoxFlat = null


func _init(slot: int = 1) -> void:
	slot_number = slot
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build_styles()
	_build_layout()
	_apply_selection_style()


func _build_styles() -> void:
	_normal_style = StyleBoxFlat.new()
	_normal_style.bg_color = Color(0.11, 0.13, 0.16, 0.97)
	_normal_style.border_color = Color(0.25, 0.30, 0.36, 1.0)
	_normal_style.set_border_width_all(1)
	_normal_style.set_corner_radius_all(3)
	_normal_style.content_margin_left = 7.0
	_normal_style.content_margin_right = 7.0
	_normal_style.content_margin_top = 6.0
	_normal_style.content_margin_bottom = 6.0

	_selected_style = _normal_style.duplicate()
	_selected_style.bg_color = Color(0.13, 0.17, 0.21, 0.99)
	_selected_style.border_color = Color(0.38, 0.90, 0.76, 1.0)
	_selected_style.set_border_width_all(2)


func _build_layout() -> void:
	var root_vbox := VBoxContainer.new()
	root_vbox.add_theme_constant_override("separation", 4)
	root_vbox.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(root_vbox)

	# Header: [slot] Name + CLASS pill.
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 6)
	header.mouse_filter = Control.MOUSE_FILTER_PASS
	root_vbox.add_child(header)

	var slot_badge := PanelContainer.new()
	var badge_style := StyleBoxFlat.new()
	badge_style.bg_color = Color(0.18, 0.24, 0.29, 1.0)
	badge_style.border_color = Color(0.36, 0.46, 0.54, 1.0)
	badge_style.set_border_width_all(1)
	badge_style.set_corner_radius_all(2)
	badge_style.content_margin_left = 5.0
	badge_style.content_margin_right = 5.0
	badge_style.content_margin_top = 1.0
	badge_style.content_margin_bottom = 1.0
	slot_badge.add_theme_stylebox_override("panel", badge_style)
	slot_badge.mouse_filter = Control.MOUSE_FILTER_PASS
	header.add_child(slot_badge)

	_slot_label = Label.new()
	_slot_label.text = str(slot_number)
	_slot_label.add_theme_font_size_override("font_size", 11)
	_slot_label.add_theme_color_override("font_color", Color(0.56, 0.94, 0.82))
	slot_badge.add_child(_slot_label)

	_name_label = Label.new()
	_name_label.text = "Empty Slot"
	_name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_label.add_theme_font_size_override("font_size", 13)
	_name_label.add_theme_color_override("font_color", Color(0.93, 0.95, 0.97))
	header.add_child(_name_label)

	var class_pill := PanelContainer.new()
	var pill_style := StyleBoxFlat.new()
	pill_style.bg_color = Color(0.19, 0.18, 0.14, 1.0)
	pill_style.border_color = Color(0.55, 0.46, 0.24, 1.0)
	pill_style.set_border_width_all(1)
	pill_style.set_corner_radius_all(2)
	pill_style.content_margin_left = 5.0
	pill_style.content_margin_right = 5.0
	pill_style.content_margin_top = 1.0
	pill_style.content_margin_bottom = 1.0
	class_pill.add_theme_stylebox_override("panel", pill_style)
	class_pill.mouse_filter = Control.MOUSE_FILTER_PASS
	header.add_child(class_pill)

	_class_label = Label.new()
	_class_label.text = "-"
	_class_label.add_theme_font_size_override("font_size", 10)
	_class_label.add_theme_color_override("font_color", Color(0.92, 0.78, 0.42))
	class_pill.add_child(_class_label)

	var divider := ColorRect.new()
	divider.custom_minimum_size = Vector2(0.0, 1.0)
	divider.color = Color(0.22, 0.27, 0.32, 0.9)
	divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_vbox.add_child(divider)

	# Body: left paper-doll, right heat + weapons.
	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 8)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.mouse_filter = Control.MOUSE_FILTER_PASS
	root_vbox.add_child(body)

	paper_doll = PaperDoll.new()
	body.add_child(paper_doll)

	var right_col := VBoxContainer.new()
	right_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right_col.add_theme_constant_override("separation", 4)
	right_col.mouse_filter = Control.MOUSE_FILTER_PASS
	body.add_child(right_col)

	var heat_header := HBoxContainer.new()
	heat_header.mouse_filter = Control.MOUSE_FILTER_PASS
	right_col.add_child(heat_header)

	var heat_title := Label.new()
	heat_title.text = "HEAT"
	heat_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heat_title.add_theme_font_size_override("font_size", 10)
	heat_title.add_theme_color_override("font_color", Color(0.64, 0.70, 0.76))
	heat_header.add_child(heat_title)

	_heat_value_label = Label.new()
	_heat_value_label.text = "0%"
	_heat_value_label.add_theme_font_size_override("font_size", 10)
	_heat_value_label.add_theme_color_override("font_color", Color(0.84, 0.89, 0.94))
	heat_header.add_child(_heat_value_label)

	heat_gauge = HeatGauge.new()
	right_col.add_child(heat_gauge)

	var weapons_title := Label.new()
	weapons_title.text = "WEAPONS"
	weapons_title.add_theme_font_size_override("font_size", 9)
	weapons_title.add_theme_color_override("font_color", Color(0.54, 0.60, 0.67))
	right_col.add_child(weapons_title)

	_weapons_box = VBoxContainer.new()
	_weapons_box.add_theme_constant_override("separation", 3)
	_weapons_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_weapons_box.mouse_filter = Control.MOUSE_FILTER_PASS
	right_col.add_child(_weapons_box)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and unit_id != null:
			card_clicked.emit(unit_id)
			accept_event()


func set_selected(selected: bool) -> void:
	if is_selected == selected:
		return
	is_selected = selected
	_apply_selection_style()


func _apply_selection_style() -> void:
	add_theme_stylebox_override("panel", _selected_style if is_selected else _normal_style)


func update_from_view(view: UnitView, uid) -> void:
	unit_id = uid
	_slot_label.text = str(slot_number)
	if view == null or uid == null or not view.has_unit(uid):
		_name_label.text = "Unassigned"
		_class_label.text = "-"
		_heat_value_label.text = "0%"
		heat_gauge.set_heat(0.0, false)
		_rebuild_weapons([])
		return

	_name_label.text = view.get_unit_name(uid)
	_class_label.text = view.get_unit_class(uid).to_upper()

	var conds := {}
	for loc in UnitView.LOCATIONS:
		conds[loc] = view.get_location_condition(uid, loc)
	paper_doll.set_conditions(conds)

	var heat := view.get_heat_fraction(uid)
	var hot := view.is_overheated(uid)
	var pct := int(round(heat * 100.0))
	_heat_value_label.text = "%d%%" % pct
	if hot or pct >= 85:
		_heat_value_label.add_theme_color_override("font_color", Color(0.96, 0.34, 0.32))
	elif pct >= 55:
		_heat_value_label.add_theme_color_override("font_color", Color(0.96, 0.72, 0.26))
	else:
		_heat_value_label.add_theme_color_override("font_color", Color(0.82, 0.90, 0.88))
	heat_gauge.set_heat(heat, hot)

	_rebuild_weapons(view.get_weapons(uid))


func _weapons_match_snapshot(weapons: Array[Dictionary]) -> bool:
	if weapons.size() != _weapon_snapshots.size():
		return false
	for i in weapons.size():
		var w := weapons[i]
		var snap := _weapon_snapshots[i]
		if String(w.get("name", "Weapon")) != snap["name"]:
			return false
		if int(w.get("status", UnitView.WeaponStatus.READY)) != int(snap["status"]):
			return false
	return true


func _rebuild_weapons(weapons: Array[Dictionary]) -> void:
	if _weapons_match_snapshot(weapons):
		return
	for child in _weapons_box.get_children():
		_weapons_box.remove_child(child)
		child.queue_free()
	_weapon_snapshots.clear()

	for w in weapons:
		var wname := String(w.get("name", "Weapon"))
		var status := int(w.get("status", UnitView.WeaponStatus.READY)) as UnitView.WeaponStatus
		var status_text := status_label_for(status)
		var status_color := status_color_for(status)

		_weapon_snapshots.append({
			"name": wname,
			"status": status,
			"status_text": status_text,
		})

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 5)
		row.mouse_filter = Control.MOUSE_FILTER_PASS
		_weapons_box.add_child(row)

		var dot_holder := CenterContainer.new()
		dot_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(dot_holder)

		var dot := ColorRect.new()
		dot.custom_minimum_size = Vector2(6.0, 6.0)
		dot.color = status_color
		dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		dot_holder.add_child(dot)

		var name_lbl := Label.new()
		name_lbl.text = wname
		name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_lbl.add_theme_font_size_override("font_size", 10)
		if status == UnitView.WeaponStatus.DESTROYED:
			name_lbl.add_theme_color_override("font_color", Color(0.58, 0.44, 0.46))
		else:
			name_lbl.add_theme_color_override("font_color", Color(0.86, 0.90, 0.93))
		row.add_child(name_lbl)

		var state_lbl := Label.new()
		state_lbl.text = status_text
		state_lbl.add_theme_font_size_override("font_size", 10)
		state_lbl.add_theme_color_override("font_color", status_color)
		row.add_child(state_lbl)


static func status_label_for(status: UnitView.WeaponStatus) -> String:
	match status:
		UnitView.WeaponStatus.READY:
			return "Ready"
		UnitView.WeaponStatus.RELOADING:
			return "Reloading"
		UnitView.WeaponStatus.DESTROYED:
			return "Destroyed"
	return "Unknown"


static func status_color_for(status: UnitView.WeaponStatus) -> Color:
	match status:
		UnitView.WeaponStatus.READY:
			return Color(0.32, 0.88, 0.56)
		UnitView.WeaponStatus.RELOADING:
			return Color(0.95, 0.74, 0.24)
		UnitView.WeaponStatus.DESTROYED:
			return Color(0.90, 0.30, 0.30)
	return Color(0.7, 0.7, 0.7)


func get_unit_name_text() -> String:
	return _name_label.text


func get_unit_class_text() -> String:
	return _class_label.text


func get_heat_fraction() -> float:
	return heat_gauge.fraction


func get_location_condition(location: String) -> UnitView.LocationCondition:
	return paper_doll.get_location_condition(location)


func get_weapon_states() -> Array[Dictionary]:
	return _weapon_snapshots.duplicate(true)
