class_name UnitCard
extends PanelContainer
## One squad member's status card in the bottom command bar:
## slot badge, name, weight class, 6-location paper-doll, heat gauge + overheat alert, and weapons.

signal card_clicked(unit_id, additive: bool)
## Double-click on the card: host selects the unit and centres the camera on it.
signal card_focused(unit_id)


class HeatGauge extends Control:
	var fraction := 0.0
	var overheated := false
	var ui_scale := 1.0

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		apply_scale(1.0)

	func apply_scale(scale_factor: float) -> void:
		ui_scale = clampf(scale_factor, 1.0, 2.5)
		custom_minimum_size = Vector2(roundf(60.0 * ui_scale), roundf(12.0 * ui_scale))
		queue_redraw()

	func set_heat(heat_fraction: float, is_hot_lock: bool = false) -> void:
		var clamped_new := maxf(0.0, heat_fraction)
		if absf(fraction - clamped_new) < 1e-5 and overheated == is_hot_lock:
			return
		fraction = clamped_new
		overheated = is_hot_lock
		queue_redraw()

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_rect(r, Color(0.05, 0.07, 0.09, 0.96), true)
		var clamped := clampf(fraction, 0.0, 1.0)
		if clamped > 0.0:
			var fill_col := Color(0.24, 0.78, 0.64)
			if overheated or fraction >= 0.85:
				fill_col = Color(0.92, 0.24, 0.22)
			elif fraction >= 0.60:
				fill_col = Color(0.94, 0.64, 0.16)
			var fill_rect := Rect2(
				Vector2(1.0, 1.0),
				Vector2(maxf(0.0, (size.x - 2.0) * clamped), maxf(0.0, size.y - 2.0))
			)
			draw_rect(fill_rect, fill_col, true)

			# Distinct non-colour hazard striping when overheated.
			if overheated:
				var step := maxf(6.0, 7.0 * ui_scale)
				var x := fill_rect.position.x
				while x < fill_rect.end.x + size.y:
					var x0 := clampf(x - size.y * 0.6, fill_rect.position.x, fill_rect.end.x)
					var x1 := clampf(x, fill_rect.position.x, fill_rect.end.x)
					if x1 > x0:
						draw_line(
							Vector2(x0, fill_rect.end.y),
							Vector2(x1, fill_rect.position.y),
							Color(0.16, 0.03, 0.03, 0.85),
							maxf(1.5, 1.8 * ui_scale)
						)
					x += step

		# Threshold ticks aligned to actual gameplay breakpoints:
		# 60% overheat recovery threshold (WeaponState.RECOVERY_FRACTION) and 85% danger threshold.
		for tick: float in [0.60, 0.85]:
			var tx: float = size.x * tick
			draw_line(
				Vector2(tx, 0.0),
				Vector2(tx, size.y),
				Color(0.75, 0.82, 0.88, 0.75),
				maxf(1.0, 1.2 * ui_scale)
			)

		var border_col := Color(0.98, 0.56, 0.26, 1.0) if overheated else Color(0.26, 0.32, 0.38, 0.95)
		draw_rect(r, border_col, false, maxf(1.0, (1.8 if overheated else 1.0) * ui_scale))


class WeaponStatusGlyph extends Control:
	var status := UnitView.WeaponStatus.READY
	var ui_scale := 1.0

	func _init(initial_status: UnitView.WeaponStatus = UnitView.WeaponStatus.READY, scale_factor: float = 1.0) -> void:
		status = initial_status
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		apply_scale(scale_factor)

	func apply_scale(scale_factor: float) -> void:
		ui_scale = clampf(scale_factor, 1.0, 2.5)
		var side := roundf(10.0 * ui_scale)
		custom_minimum_size = Vector2(side, side)
		queue_redraw()

	func _draw() -> void:
		var col := UnitCard.status_color_for(status)
		var c := size * 0.5
		var r := minf(size.x, size.y) * 0.44
		var stroke := maxf(1.4, 1.6 * ui_scale)
		match status:
			UnitView.WeaponStatus.READY:
				# Filled circle.
				draw_circle(c, r, col)
			UnitView.WeaponStatus.RELOADING:
				# Open ring.
				draw_arc(c, r, 0.0, TAU, 16, col, stroke)
			UnitView.WeaponStatus.HEAT_LOCKED:
				# Upward warning triangle.
				draw_colored_polygon(PackedVector2Array([
					Vector2(c.x, c.y - r),
					Vector2(c.x + r, c.y + r),
					Vector2(c.x - r, c.y + r),
				]), col)
			UnitView.WeaponStatus.DISABLED:
				# Horizontal bar.
				draw_line(Vector2(c.x - r, c.y), Vector2(c.x + r, c.y), col, stroke)
			UnitView.WeaponStatus.DESTROYED:
				# Bold X cross.
				draw_line(Vector2(c.x - r, c.y - r), Vector2(c.x + r, c.y + r), col, stroke)
				draw_line(Vector2(c.x - r, c.y + r), Vector2(c.x + r, c.y - r), col, stroke)


var slot_number := 1
var unit_id = null
var is_selected := false
var is_overheated_state := false
var ui_scale := 1.0

var paper_doll: PaperDoll = null
var heat_gauge: HeatGauge = null
var overheat_badge: PanelContainer = null

var _root_vbox: VBoxContainer = null
var _header_hbox: HBoxContainer = null
var _body_hbox: HBoxContainer = null
var _right_col: VBoxContainer = null
var _slot_badge: PanelContainer = null
var _class_pill: PanelContainer = null
var _slot_label: Label = null
var _name_label: Label = null
var _class_label: Label = null
var _movement_label: Label = null
var _heat_title_label: Label = null
var _overheat_label: Label = null
var _heat_value_label: Label = null
var _weapons_box: VBoxContainer = null
var _weapon_snapshots: Array[Dictionary] = []

var _normal_style: StyleBoxFlat = null
var _selected_style: StyleBoxFlat = null
var _slot_normal_style: StyleBoxFlat = null
var _slot_selected_style: StyleBoxFlat = null

## Double-click window and last left-click on this card.
const DOUBLE_CLICK_SEC := 0.3
const DOUBLE_CLICK_PX := 12.0

var _last_click_time := -100.0
var _last_click_pos := Vector2.ZERO
## Monotonic time source for the double-click window (tests can rewind it).
var _now_provider := Callable()


## Override the clock the double-click window reads (tests).
func set_now_provider(c: Callable) -> void:
	_now_provider = c


func _now() -> float:
	return float(_now_provider.call()) if _now_provider.is_valid() else Time.get_ticks_msec() / 1000.0


func _init(slot: int = 1) -> void:
	slot_number = slot
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build_styles()
	_build_layout()
	apply_scale(1.0)
	_apply_selection_style()


func _build_styles() -> void:
	_normal_style = StyleBoxFlat.new()
	_normal_style.bg_color = Color(0.11, 0.13, 0.16, 0.97)
	_normal_style.border_color = Color(0.25, 0.30, 0.36, 1.0)
	_normal_style.set_border_width_all(1)
	_normal_style.set_corner_radius_all(3)

	_selected_style = _normal_style.duplicate()
	_selected_style.bg_color = Color(0.13, 0.18, 0.22, 0.99)
	_selected_style.border_color = Color(0.28, 0.92, 0.86, 1.0)
	_selected_style.set_border_width_all(3)

	_slot_normal_style = StyleBoxFlat.new()
	_slot_normal_style.bg_color = Color(0.18, 0.23, 0.28, 1.0)
	_slot_normal_style.border_color = Color(0.36, 0.46, 0.54, 1.0)
	_slot_normal_style.set_border_width_all(1)
	_slot_normal_style.set_corner_radius_all(2)

	_slot_selected_style = _slot_normal_style.duplicate()
	_slot_selected_style.bg_color = Color(0.18, 0.42, 0.42, 1.0)
	_slot_selected_style.border_color = Color(0.42, 0.96, 0.88, 1.0)


func _build_layout() -> void:
	_root_vbox = VBoxContainer.new()
	_root_vbox.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(_root_vbox)

	# Header: [slot] Name + CLASS pill.
	_header_hbox = HBoxContainer.new()
	_header_hbox.mouse_filter = Control.MOUSE_FILTER_PASS
	_root_vbox.add_child(_header_hbox)

	_slot_badge = PanelContainer.new()
	_slot_badge.mouse_filter = Control.MOUSE_FILTER_PASS
	_header_hbox.add_child(_slot_badge)

	_slot_label = Label.new()
	_slot_label.text = str(slot_number)
	_slot_label.add_theme_color_override("font_color", Color(0.64, 0.96, 0.88))
	_slot_badge.add_child(_slot_label)

	_name_label = Label.new()
	_name_label.text = "Unassigned"
	_name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_label.add_theme_color_override("font_color", Color(0.94, 0.96, 0.98))
	_header_hbox.add_child(_name_label)

	_class_pill = PanelContainer.new()
	var pill_style := StyleBoxFlat.new()
	pill_style.bg_color = Color(0.19, 0.18, 0.14, 1.0)
	pill_style.border_color = Color(0.55, 0.46, 0.24, 1.0)
	pill_style.set_border_width_all(1)
	pill_style.set_corner_radius_all(2)
	pill_style.content_margin_left = 5.0
	pill_style.content_margin_right = 5.0
	pill_style.content_margin_top = 1.0
	pill_style.content_margin_bottom = 1.0
	_class_pill.add_theme_stylebox_override("panel", pill_style)
	_class_pill.mouse_filter = Control.MOUSE_FILTER_PASS
	_header_hbox.add_child(_class_pill)

	_class_label = Label.new()
	_class_label.text = "-"
	_class_label.add_theme_color_override("font_color", Color(0.94, 0.80, 0.44))
	_class_pill.add_child(_class_label)

	var divider := ColorRect.new()
	divider.custom_minimum_size = Vector2(0.0, 1.0)
	divider.color = Color(0.22, 0.27, 0.32, 0.9)
	divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root_vbox.add_child(divider)

	# Movement line: what the unit's movement order is doing (pace, or Idle).
	_movement_label = Label.new()
	_movement_label.text = ""
	_movement_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_movement_label.add_theme_color_override("font_color", Color(0.62, 0.66, 0.70))
	_root_vbox.add_child(_movement_label)

	# Body: left paper-doll, right heat + weapons.
	_body_hbox = HBoxContainer.new()
	_body_hbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body_hbox.mouse_filter = Control.MOUSE_FILTER_PASS
	_root_vbox.add_child(_body_hbox)

	paper_doll = PaperDoll.new()
	_body_hbox.add_child(paper_doll)

	_right_col = VBoxContainer.new()
	_right_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_right_col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_right_col.mouse_filter = Control.MOUSE_FILTER_PASS
	_body_hbox.add_child(_right_col)

	var heat_header := HBoxContainer.new()
	heat_header.add_theme_constant_override("separation", 4)
	heat_header.mouse_filter = Control.MOUSE_FILTER_PASS
	_right_col.add_child(heat_header)

	_heat_title_label = Label.new()
	_heat_title_label.text = "HEAT"
	_heat_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_heat_title_label.add_theme_color_override("font_color", Color(0.72, 0.78, 0.84))
	heat_header.add_child(_heat_title_label)

	overheat_badge = PanelContainer.new()
	overheat_badge.visible = false
	overheat_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var oh_style := StyleBoxFlat.new()
	oh_style.bg_color = Color(0.42, 0.10, 0.10, 1.0)
	oh_style.border_color = Color(1.00, 0.62, 0.24, 1.0)
	oh_style.set_border_width_all(1)
	oh_style.set_corner_radius_all(2)
	oh_style.content_margin_left = 4.0
	oh_style.content_margin_right = 4.0
	oh_style.content_margin_top = 0.0
	oh_style.content_margin_bottom = 0.0
	overheat_badge.add_theme_stylebox_override("panel", oh_style)
	heat_header.add_child(overheat_badge)

	_overheat_label = Label.new()
	_overheat_label.text = "! OVERHEAT"
	_overheat_label.add_theme_color_override("font_color", Color(1.00, 0.90, 0.62))
	overheat_badge.add_child(_overheat_label)

	_heat_value_label = Label.new()
	_heat_value_label.text = "0%"
	_heat_value_label.add_theme_color_override("font_color", Color(0.86, 0.91, 0.95))
	heat_header.add_child(_heat_value_label)

	heat_gauge = HeatGauge.new()
	_right_col.add_child(heat_gauge)

	_weapons_box = VBoxContainer.new()
	_weapons_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_weapons_box.mouse_filter = Control.MOUSE_FILTER_PASS
	_right_col.add_child(_weapons_box)


func apply_scale(scale_factor: float) -> void:
	var clamped := clampf(scale_factor, 1.0, 2.5)
	var changed := absf(ui_scale - clamped) >= 1e-3
	ui_scale = clamped

	var pad_h := roundf(5.0 * ui_scale)
	var pad_v := roundf(5.0 * ui_scale)
	for st: StyleBoxFlat in [_normal_style, _selected_style]:
		st.content_margin_left = pad_h
		st.content_margin_right = pad_h
		st.content_margin_top = pad_v
		st.content_margin_bottom = pad_v
	_normal_style.set_border_width_all(maxi(1, roundi(1.0 * ui_scale)))
	_selected_style.set_border_width_all(maxi(3, roundi(3.0 * ui_scale)))

	for bst: StyleBoxFlat in [_slot_normal_style, _slot_selected_style]:
		bst.content_margin_left = roundf(5.0 * ui_scale)
		bst.content_margin_right = roundf(5.0 * ui_scale)
		bst.content_margin_top = roundf(1.0 * ui_scale)
		bst.content_margin_bottom = roundf(1.0 * ui_scale)

	_root_vbox.add_theme_constant_override("separation", roundi(4.0 * ui_scale))
	_header_hbox.add_theme_constant_override("separation", roundi(5.0 * ui_scale))
	_body_hbox.add_theme_constant_override("separation", roundi(5.0 * ui_scale))
	_right_col.add_theme_constant_override("separation", roundi(4.0 * ui_scale))
	_weapons_box.add_theme_constant_override("separation", roundi(3.0 * ui_scale))

	var px_12 := maxi(12, roundi(12.0 * ui_scale))
	var px_14 := maxi(14, roundi(14.0 * ui_scale))
	_slot_label.add_theme_font_size_override("font_size", px_12)
	_name_label.add_theme_font_size_override("font_size", px_14)
	_class_label.add_theme_font_size_override("font_size", px_12)
	_movement_label.add_theme_font_size_override("font_size", px_12)
	_heat_title_label.add_theme_font_size_override("font_size", px_12)
	_overheat_label.add_theme_font_size_override("font_size", px_12)
	_heat_value_label.add_theme_font_size_override("font_size", px_12)

	paper_doll.apply_scale(ui_scale)
	heat_gauge.apply_scale(ui_scale)

	if changed and not _weapon_snapshots.is_empty():
		var saved := _weapon_snapshots.duplicate(true)
		_weapon_snapshots.clear()
		_rebuild_weapons(saved)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and unit_id != null:
			card_clicked.emit(unit_id, mb.shift_pressed)
			var now := _now()
			if now - _last_click_time <= DOUBLE_CLICK_SEC \
					and mb.position.distance_to(_last_click_pos) <= DOUBLE_CLICK_PX:
				_last_click_time = -100.0
				card_focused.emit(unit_id)
			else:
				_last_click_time = now
				_last_click_pos = mb.position
			accept_event()


func set_selected(selected: bool) -> void:
	if is_selected == selected:
		return
	is_selected = selected
	_apply_selection_style()


func _apply_selection_style() -> void:
	add_theme_stylebox_override("panel", _selected_style if is_selected else _normal_style)
	_slot_badge.add_theme_stylebox_override("panel", _slot_selected_style if is_selected else _slot_normal_style)
	_slot_label.text = ("*%d" % slot_number) if is_selected else str(slot_number)


func update_from_view(view: UnitView, uid) -> void:
	unit_id = uid
	_slot_label.text = ("*%d" % slot_number) if is_selected else str(slot_number)
	if view == null or uid == null or not view.has_unit(uid):
		is_overheated_state = false
		_name_label.text = "Unassigned"
		_class_label.text = "-"
		_movement_label.text = ""
		_heat_value_label.text = "0%"
		overheat_badge.visible = false
		heat_gauge.set_heat(0.0, false)
		paper_doll.reset_unassigned()
		_rebuild_weapons([])
		return

	var dead := view.is_destroyed(uid)
	_name_label.text = view.get_unit_name(uid)
	_class_label.text = "DESTROYED" if dead else view.get_unit_class(uid).to_upper()
	_movement_label.text = movement_line_text(view, uid)
	_movement_label.add_theme_color_override("font_color",
		Color(0.55, 0.85, 0.82) if _movement_label.text != "Idle" else Color(0.62, 0.66, 0.70))

	var conds := {}
	for loc in UnitView.LOCATIONS:
		conds[loc] = view.get_location_condition(uid, loc)
	paper_doll.set_conditions(conds)

	var heat := view.get_heat_fraction(uid)
	var hot := view.is_overheated(uid)
	is_overheated_state = hot
	overheat_badge.visible = hot
	var pct := int(round(heat * 100.0))
	_heat_value_label.text = "%d%%" % pct
	if hot or pct >= 85:
		_heat_value_label.add_theme_color_override("font_color", Color(0.98, 0.42, 0.38))
	elif pct >= 60:
		_heat_value_label.add_theme_color_override("font_color", Color(0.98, 0.76, 0.28))
	else:
		_heat_value_label.add_theme_color_override("font_color", Color(0.84, 0.92, 0.90))
	heat_gauge.set_heat(heat, hot)

	var resolved_weapons: Array[Dictionary] = []
	for w in view.get_weapons(uid):
		var copy := (w as Dictionary).duplicate()
		var st := int(copy.get("status", UnitView.WeaponStatus.READY)) as UnitView.WeaponStatus
		var loc := String(copy.get("location", "torso"))
		if view.get_location_condition(uid, loc) == UnitView.LocationCondition.DESTROYED:
			st = UnitView.WeaponStatus.DESTROYED
		elif dead and st != UnitView.WeaponStatus.DESTROYED:
			st = UnitView.WeaponStatus.DISABLED
		elif hot and st == UnitView.WeaponStatus.READY:
			st = UnitView.WeaponStatus.HEAT_LOCKED
		copy["status"] = st
		resolved_weapons.append(copy)

	_rebuild_weapons(resolved_weapons)


func _weapons_match_snapshot(weapons: Array[Dictionary]) -> bool:
	if weapons.size() != _weapon_snapshots.size():
		return false
	for i in weapons.size():
		var w := weapons[i]
		var snap := _weapon_snapshots[i]
		if String(w.get("name", "Weapon")) != snap["name"]:
			return false
		if String(w.get("location", "torso")) != snap["location"]:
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

	var px_12 := maxi(12, roundi(12.0 * ui_scale))
	for w in weapons:
		var wname := String(w.get("name", "Weapon"))
		var loc := String(w.get("location", "torso"))
		var loc_short := UnitView.short_location_label(loc)
		var status := int(w.get("status", UnitView.WeaponStatus.READY)) as UnitView.WeaponStatus
		var status_text := status_label_for(status)
		var status_color := status_color_for(status)

		_weapon_snapshots.append({
			"name": wname,
			"location": loc,
			"location_short": loc_short,
			"status": status,
			"status_text": status_text,
		})

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", maxi(4, roundi(4.0 * ui_scale)))
		row.mouse_filter = Control.MOUSE_FILTER_PASS
		_weapons_box.add_child(row)

		var glyph_holder := CenterContainer.new()
		glyph_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(glyph_holder)

		var glyph := WeaponStatusGlyph.new(status, ui_scale)
		glyph_holder.add_child(glyph)

		var name_lbl := Label.new()
		name_lbl.text = "%s %s" % [loc_short, wname]
		name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name_lbl.add_theme_font_size_override("font_size", px_12)
		if status == UnitView.WeaponStatus.DESTROYED or status == UnitView.WeaponStatus.DISABLED:
			name_lbl.add_theme_color_override("font_color", Color(0.62, 0.50, 0.52))
		else:
			name_lbl.add_theme_color_override("font_color", Color(0.88, 0.92, 0.95))
		row.add_child(name_lbl)

		var state_lbl := Label.new()
		state_lbl.text = status_text
		state_lbl.add_theme_font_size_override("font_size", px_12)
		state_lbl.add_theme_color_override("font_color", status_color)
		row.add_child(state_lbl)


static func status_label_for(status: UnitView.WeaponStatus) -> String:
	match status:
		UnitView.WeaponStatus.READY:
			return "Ready"
		UnitView.WeaponStatus.RELOADING:
			return "Reloading"
		UnitView.WeaponStatus.HEAT_LOCKED:
			return "Heat Lock"
		UnitView.WeaponStatus.DISABLED:
			return "Offline"
		UnitView.WeaponStatus.DESTROYED:
			return "Destroyed"
	return "Unknown"


static func status_color_for(status: UnitView.WeaponStatus) -> Color:
	match status:
		UnitView.WeaponStatus.READY:
			return Color(0.34, 0.90, 0.58)
		UnitView.WeaponStatus.RELOADING:
			return Color(0.96, 0.76, 0.24)
		UnitView.WeaponStatus.HEAT_LOCKED:
			return Color(1.00, 0.50, 0.20)
		UnitView.WeaponStatus.DISABLED:
			return Color(0.62, 0.66, 0.70)
		UnitView.WeaponStatus.DESTROYED:
			return Color(0.94, 0.34, 0.34)
	return Color(0.7, 0.7, 0.7)


func get_unit_name_text() -> String:
	return _name_label.text


## The card's movement line: the walk order's pace ("Moving: Together,
## walking"), plain Walking / Running when the order was given to the unit
## alone, "Moving" while it closes on a target, "Idle" with no order.
static func movement_line_text(view: UnitView, uid) -> String:
	var pace := view.get_move_pace(uid)
	if pace >= 0:
		if view.move_order_is_single(uid):
			return "Moving: Walking" if pace == SimUnit.Pace.TOGETHER_WALK else "Moving: Running"
		return "Moving: " + UnitView.pace_name(pace)
	if view.is_closing_on_target(uid):
		return "Moving"
	return "Idle"


func get_movement_text() -> String:
	return _movement_label.text


func get_unit_class_text() -> String:
	return _class_label.text


func get_heat_fraction() -> float:
	return heat_gauge.fraction


func is_overheat_alert_visible() -> bool:
	return overheat_badge != null and overheat_badge.visible


func get_location_condition(location: String) -> UnitView.LocationCondition:
	return paper_doll.get_location_condition(location)


func get_weapon_states() -> Array[Dictionary]:
	return _weapon_snapshots.duplicate(true)
