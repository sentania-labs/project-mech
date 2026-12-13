class_name PaperDoll
extends Control
## Six-location mech condition diagram (head, torso, arm_left, arm_right, leg_left, leg_right).
## Oriented facing UP (forward arrow at top, mech's Left on left, mech's Right on right),
## with both distinct colours and high-contrast geometric pattern marks per condition.

var is_unassigned := false
var ui_scale := 1.0

var _conditions: Dictionary = {
	"head": UnitView.LocationCondition.ARMOUR_INTACT,
	"torso": UnitView.LocationCondition.ARMOUR_INTACT,
	"arm_left": UnitView.LocationCondition.ARMOUR_INTACT,
	"arm_right": UnitView.LocationCondition.ARMOUR_INTACT,
	"leg_left": UnitView.LocationCondition.ARMOUR_INTACT,
	"leg_right": UnitView.LocationCondition.ARMOUR_INTACT,
}


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS
	apply_scale(1.0)


func apply_scale(scale_factor: float) -> void:
	var clamped := clampf(scale_factor, 1.0, 2.5)
	if absf(ui_scale - clamped) < 1e-3 and custom_minimum_size.x > 0.0:
		return
	ui_scale = clamped
	custom_minimum_size = Vector2(roundf(56.0 * ui_scale), roundf(122.0 * ui_scale))
	queue_redraw()


static func fill_color_for(cond: UnitView.LocationCondition) -> Color:
	match cond:
		UnitView.LocationCondition.ARMOUR_INTACT:
			return Color(0.20, 0.68, 0.43, 1.0)
		UnitView.LocationCondition.ARMOUR_GONE:
			return Color(0.92, 0.74, 0.18, 1.0)
		UnitView.LocationCondition.STRUCTURE_DAMAGED:
			return Color(0.88, 0.36, 0.12, 1.0)
		UnitView.LocationCondition.DESTROYED:
			return Color(0.14, 0.07, 0.08, 1.0)
	return Color(0.3, 0.3, 0.3, 1.0)


static func border_color_for(cond: UnitView.LocationCondition) -> Color:
	match cond:
		UnitView.LocationCondition.ARMOUR_INTACT:
			return Color(0.48, 0.94, 0.68, 1.0)
		UnitView.LocationCondition.ARMOUR_GONE:
			return Color(1.00, 0.90, 0.46, 1.0)
		UnitView.LocationCondition.STRUCTURE_DAMAGED:
			return Color(1.00, 0.64, 0.32, 1.0)
		UnitView.LocationCondition.DESTROYED:
			return Color(0.94, 0.28, 0.30, 1.0)
	return Color(0.5, 0.5, 0.5, 1.0)


## Shared swatch renderer so the command bar legend matches the exact fill + pattern marks on the doll.
static func draw_condition_swatch(
		canvas: CanvasItem,
		rect: Rect2,
		cond: UnitView.LocationCondition,
		scale_factor: float = 1.0) -> void:
	var fill := fill_color_for(cond)
	var border := border_color_for(cond)
	canvas.draw_rect(rect, fill, true)
	var inset := rect.grow(-2.0 * scale_factor)
	if inset.size.x > 1.0 and inset.size.y > 1.0:
		_draw_box_pattern(canvas, inset.position, inset.end, cond, border, scale_factor)
	canvas.draw_rect(rect, border, false, maxf(1.2, 1.3 * scale_factor))


static func _draw_box_pattern(
		canvas: CanvasItem,
		a: Vector2,
		b: Vector2,
		cond: UnitView.LocationCondition,
		border: Color,
		scale_factor: float) -> void:
	var stroke := maxf(1.6, 1.9 * scale_factor)
	match cond:
		UnitView.LocationCondition.ARMOUR_GONE:
			# Two bold horizontal bands indicating stripped outer armour.
			var y1 := lerpf(a.y, b.y, 0.34)
			var y2 := lerpf(a.y, b.y, 0.68)
			var dark := Color(0.16, 0.11, 0.02, 0.95)
			canvas.draw_line(Vector2(a.x, y1), Vector2(b.x, y1), dark, stroke)
			canvas.draw_line(Vector2(a.x, y2), Vector2(b.x, y2), dark, stroke)
		UnitView.LocationCondition.STRUCTURE_DAMAGED:
			# Bold double diagonal slashes indicating internal structure damage.
			var dark_s := Color(0.18, 0.05, 0.01, 0.96)
			var mid_a := Vector2(lerpf(a.x, b.x, 0.35), b.y)
			var mid_b := Vector2(b.x, lerpf(a.y, b.y, 0.35))
			var top_a := Vector2(a.x, lerpf(a.y, b.y, 0.65))
			var top_b := Vector2(lerpf(a.x, b.x, 0.65), a.y)
			canvas.draw_line(top_a, top_b, dark_s, stroke)
			canvas.draw_line(mid_a, mid_b, dark_s, stroke)
		UnitView.LocationCondition.DESTROYED:
			# Bold corner-to-corner red X cross-out.
			canvas.draw_line(a, b, border, stroke * 1.1)
			canvas.draw_line(Vector2(a.x, b.y), Vector2(b.x, a.y), border, stroke * 1.1)


func reset_unassigned() -> void:
	var changed := not is_unassigned
	is_unassigned = true
	for loc in UnitView.LOCATIONS:
		if _conditions.get(loc) != UnitView.LocationCondition.ARMOUR_INTACT:
			_conditions[loc] = UnitView.LocationCondition.ARMOUR_INTACT
			changed = true
	if changed:
		queue_redraw()


func set_conditions(conditions: Dictionary) -> void:
	var changed := is_unassigned
	is_unassigned = false
	for loc in UnitView.LOCATIONS:
		if conditions.has(loc) and _conditions.get(loc) != conditions[loc]:
			_conditions[loc] = conditions[loc]
			changed = true
	if changed:
		queue_redraw()


func set_location_condition(location: String, condition: UnitView.LocationCondition) -> void:
	if location not in UnitView.LOCATIONS:
		return
	if is_unassigned or _conditions.get(location) != condition:
		is_unassigned = false
		_conditions[location] = condition
		queue_redraw()


func get_location_condition(location: String) -> UnitView.LocationCondition:
	return _conditions.get(location, UnitView.LocationCondition.ARMOUR_INTACT)


func get_location_color(location: String) -> Color:
	if is_unassigned:
		return Color(0.14, 0.17, 0.20, 1.0)
	return fill_color_for(get_location_condition(location))


func _draw() -> void:
	var w := size.x
	var h := size.y
	if w < 10.0 or h < 10.0:
		return

	draw_rect(Rect2(Vector2.ZERO, size), Color(0.06, 0.08, 0.10, 0.94), true)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.22, 0.28, 0.34, 0.95), false, maxf(1.0, ui_scale))

	# Orientation header: L on left, upward forward-facing chevron ▲ in centre, R on right.
	# Minimum 12 px at 720p, scaled proportionally with resolution.
	var label_px := maxi(12, roundi(12.0 * ui_scale))
	var header_h := roundf(16.0 * ui_scale)
	var font := ThemeDB.fallback_font
	if font != null:
		var lbl_col := Color(0.80, 0.87, 0.93) if not is_unassigned else Color(0.42, 0.48, 0.54)
		var baseline_y := roundf(12.5 * ui_scale)
		draw_string(font, Vector2(3.0 * ui_scale, baseline_y), "L", HORIZONTAL_ALIGNMENT_LEFT, -1, label_px, lbl_col)
		var r_w := font.get_string_size("R", HORIZONTAL_ALIGNMENT_LEFT, -1, label_px).x
		draw_string(font, Vector2(w - r_w - 3.0 * ui_scale, baseline_y), "R", HORIZONTAL_ALIGNMENT_LEFT, -1, label_px, lbl_col)

	# Forward-pointing nose arrow at top centre indicating mech faces UP (forward).
	var cx := w * 0.5
	var arrow_col := Color(0.54, 0.90, 0.82) if not is_unassigned else Color(0.36, 0.42, 0.48)
	var arrow_top := roundf(3.0 * ui_scale)
	var arrow_bot := roundf(11.5 * ui_scale)
	var arrow_hw := roundf(4.5 * ui_scale)
	draw_colored_polygon(PackedVector2Array([
		Vector2(cx, arrow_top),
		Vector2(cx + arrow_hw, arrow_bot),
		Vector2(cx - arrow_hw, arrow_bot),
	]), arrow_col)

	var body_h := maxf(10.0, h - header_h)
	var shapes := _build_part_polygons(w, body_h, header_h)
	for loc in UnitView.LOCATIONS:
		var poly: PackedVector2Array = shapes[loc]
		var outline := poly.duplicate()
		outline.append(poly[0])
		if is_unassigned:
			draw_colored_polygon(poly, Color(0.12, 0.14, 0.17, 0.7))
			draw_polyline(outline, Color(0.28, 0.33, 0.38, 0.8), maxf(1.0, 1.1 * ui_scale))
		else:
			var cond := get_location_condition(loc)
			var fill := fill_color_for(cond)
			var border := border_color_for(cond)
			draw_colored_polygon(poly, fill)
			_draw_condition_detail(poly, cond, border)
			draw_polyline(outline, border, maxf(1.3, 1.5 * ui_scale))


func _build_part_polygons(w: float, bh: float, y0: float) -> Dictionary:
	var cx := w * 0.5
	return {
		"head": PackedVector2Array([
			Vector2(cx - w * 0.12, y0 + bh * 0.03),
			Vector2(cx + w * 0.12, y0 + bh * 0.03),
			Vector2(cx + w * 0.15, y0 + bh * 0.14),
			Vector2(cx - w * 0.15, y0 + bh * 0.14),
		]),
		"torso": PackedVector2Array([
			Vector2(cx - w * 0.16, y0 + bh * 0.19),
			Vector2(cx + w * 0.16, y0 + bh * 0.19),
			Vector2(cx + w * 0.19, y0 + bh * 0.29),
			Vector2(cx + w * 0.14, y0 + bh * 0.52),
			Vector2(cx - w * 0.14, y0 + bh * 0.52),
			Vector2(cx - w * 0.19, y0 + bh * 0.29),
		]),
		"arm_left": PackedVector2Array([
			Vector2(cx - w * 0.45, y0 + bh * 0.21),
			Vector2(cx - w * 0.27, y0 + bh * 0.19),
			Vector2(cx - w * 0.26, y0 + bh * 0.55),
			Vector2(cx - w * 0.42, y0 + bh * 0.55),
			Vector2(cx - w * 0.46, y0 + bh * 0.35),
		]),
		"arm_right": PackedVector2Array([
			Vector2(cx + w * 0.27, y0 + bh * 0.19),
			Vector2(cx + w * 0.45, y0 + bh * 0.21),
			Vector2(cx + w * 0.46, y0 + bh * 0.35),
			Vector2(cx + w * 0.42, y0 + bh * 0.55),
			Vector2(cx + w * 0.26, y0 + bh * 0.55),
		]),
		"leg_left": PackedVector2Array([
			Vector2(cx - w * 0.21, y0 + bh * 0.58),
			Vector2(cx - w * 0.05, y0 + bh * 0.58),
			Vector2(cx - w * 0.06, y0 + bh * 0.95),
			Vector2(cx - w * 0.26, y0 + bh * 0.95),
			Vector2(cx - w * 0.23, y0 + bh * 0.85),
		]),
		"leg_right": PackedVector2Array([
			Vector2(cx + w * 0.05, y0 + bh * 0.58),
			Vector2(cx + w * 0.21, y0 + bh * 0.58),
			Vector2(cx + w * 0.23, y0 + bh * 0.85),
			Vector2(cx + w * 0.26, y0 + bh * 0.95),
			Vector2(cx + w * 0.06, y0 + bh * 0.95),
		]),
	}


func _draw_condition_detail(poly: PackedVector2Array, cond: UnitView.LocationCondition, border: Color) -> void:
	var min_pt := poly[0]
	var max_pt := poly[0]
	for pt in poly:
		min_pt.x = minf(min_pt.x, pt.x)
		min_pt.y = minf(min_pt.y, pt.y)
		max_pt.x = maxf(max_pt.x, pt.x)
		max_pt.y = maxf(max_pt.y, pt.y)
	var pad := Vector2(2.2 * ui_scale, 2.2 * ui_scale)
	var a := min_pt + pad
	var b := max_pt - pad
	if b.x <= a.x or b.y <= a.y:
		return
	_draw_box_pattern(self, a, b, cond, border, ui_scale)
