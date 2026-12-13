class_name PaperDoll
extends Control
## Six-location mech condition diagram (head, torso, arm_left, arm_right, leg_left, leg_right).
## Coloured and patterned by UnitView.LocationCondition so damage is clear at a glance.

var _conditions: Dictionary = {
	"head": UnitView.LocationCondition.ARMOUR_INTACT,
	"torso": UnitView.LocationCondition.ARMOUR_INTACT,
	"arm_left": UnitView.LocationCondition.ARMOUR_INTACT,
	"arm_right": UnitView.LocationCondition.ARMOUR_INTACT,
	"leg_left": UnitView.LocationCondition.ARMOUR_INTACT,
	"leg_right": UnitView.LocationCondition.ARMOUR_INTACT,
}


func _init() -> void:
	custom_minimum_size = Vector2(66.0, 114.0)
	mouse_filter = Control.MOUSE_FILTER_PASS


static func fill_color_for(cond: UnitView.LocationCondition) -> Color:
	match cond:
		UnitView.LocationCondition.ARMOUR_INTACT:
			return Color(0.20, 0.68, 0.43, 1.0)
		UnitView.LocationCondition.ARMOUR_GONE:
			return Color(0.88, 0.70, 0.16, 1.0)
		UnitView.LocationCondition.STRUCTURE_DAMAGED:
			return Color(0.90, 0.39, 0.13, 1.0)
		UnitView.LocationCondition.DESTROYED:
			return Color(0.22, 0.09, 0.11, 1.0)
	return Color(0.3, 0.3, 0.3, 1.0)


static func border_color_for(cond: UnitView.LocationCondition) -> Color:
	match cond:
		UnitView.LocationCondition.ARMOUR_INTACT:
			return Color(0.46, 0.92, 0.66, 1.0)
		UnitView.LocationCondition.ARMOUR_GONE:
			return Color(1.00, 0.88, 0.42, 1.0)
		UnitView.LocationCondition.STRUCTURE_DAMAGED:
			return Color(1.00, 0.62, 0.32, 1.0)
		UnitView.LocationCondition.DESTROYED:
			return Color(0.88, 0.25, 0.27, 1.0)
	return Color(0.5, 0.5, 0.5, 1.0)


func set_conditions(conditions: Dictionary) -> void:
	var changed := false
	for loc in UnitView.LOCATIONS:
		if conditions.has(loc) and _conditions.get(loc) != conditions[loc]:
			_conditions[loc] = conditions[loc]
			changed = true
	if changed:
		queue_redraw()


func set_location_condition(location: String, condition: UnitView.LocationCondition) -> void:
	if location not in UnitView.LOCATIONS:
		return
	if _conditions.get(location) != condition:
		_conditions[location] = condition
		queue_redraw()


func get_location_condition(location: String) -> UnitView.LocationCondition:
	return _conditions.get(location, UnitView.LocationCondition.ARMOUR_INTACT)


func get_location_color(location: String) -> Color:
	return fill_color_for(get_location_condition(location))


func _draw() -> void:
	var w := size.x
	var h := size.y
	if w < 10.0 or h < 10.0:
		return

	# Subtle tactical frame behind diagram.
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.07, 0.09, 0.11, 0.9), true)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.20, 0.25, 0.30, 0.9), false, 1.0)

	var font := ThemeDB.fallback_font
	if font != null:
		draw_string(font, Vector2(4.0, 10.0), "L", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(0.52, 0.58, 0.65))
		draw_string(font, Vector2(w - 10.0, 10.0), "R", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(0.52, 0.58, 0.65))

	var shapes := _build_part_polygons(w, h)
	for loc in UnitView.LOCATIONS:
		var poly: PackedVector2Array = shapes[loc]
		var cond := get_location_condition(loc)
		var fill := fill_color_for(cond)
		var border := border_color_for(cond)
		draw_colored_polygon(poly, fill)
		var outline := poly.duplicate()
		outline.append(poly[0])
		draw_polyline(outline, border, 1.4)
		_draw_condition_detail(poly, cond, border)


func _build_part_polygons(w: float, h: float) -> Dictionary:
	var cx := w * 0.5
	return {
		"head": PackedVector2Array([
			Vector2(cx - w * 0.11, h * 0.06),
			Vector2(cx + w * 0.11, h * 0.06),
			Vector2(cx + w * 0.14, h * 0.16),
			Vector2(cx - w * 0.14, h * 0.16),
		]),
		"torso": PackedVector2Array([
			Vector2(cx - w * 0.16, h * 0.22),
			Vector2(cx + w * 0.16, h * 0.22),
			Vector2(cx + w * 0.19, h * 0.31),
			Vector2(cx + w * 0.14, h * 0.52),
			Vector2(cx - w * 0.14, h * 0.52),
			Vector2(cx - w * 0.19, h * 0.31),
		]),
		"arm_left": PackedVector2Array([
			Vector2(cx - w * 0.44, h * 0.23),
			Vector2(cx - w * 0.27, h * 0.21),
			Vector2(cx - w * 0.26, h * 0.55),
			Vector2(cx - w * 0.41, h * 0.55),
			Vector2(cx - w * 0.45, h * 0.35),
		]),
		"arm_right": PackedVector2Array([
			Vector2(cx + w * 0.27, h * 0.21),
			Vector2(cx + w * 0.44, h * 0.23),
			Vector2(cx + w * 0.45, h * 0.35),
			Vector2(cx + w * 0.41, h * 0.55),
			Vector2(cx + w * 0.26, h * 0.55),
		]),
		"leg_left": PackedVector2Array([
			Vector2(cx - w * 0.21, h * 0.58),
			Vector2(cx - w * 0.05, h * 0.58),
			Vector2(cx - w * 0.06, h * 0.93),
			Vector2(cx - w * 0.25, h * 0.93),
			Vector2(cx - w * 0.22, h * 0.84),
		]),
		"leg_right": PackedVector2Array([
			Vector2(cx + w * 0.05, h * 0.58),
			Vector2(cx + w * 0.21, h * 0.58),
			Vector2(cx + w * 0.22, h * 0.84),
			Vector2(cx + w * 0.25, h * 0.93),
			Vector2(cx + w * 0.06, h * 0.93),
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
	var pad := Vector2(2.5, 2.5)
	var a := min_pt + pad
	var b := max_pt - pad
	if b.x <= a.x or b.y <= a.y:
		return

	match cond:
		UnitView.LocationCondition.ARMOUR_GONE:
			var mid_y := (a.y + b.y) * 0.5
			draw_line(Vector2(a.x, mid_y), Vector2(b.x, mid_y), Color(0.25, 0.18, 0.04, 0.85), 1.4)
		UnitView.LocationCondition.STRUCTURE_DAMAGED:
			draw_line(Vector2(a.x, b.y), Vector2(b.x, a.y), Color(0.28, 0.08, 0.02, 0.9), 1.5)
		UnitView.LocationCondition.DESTROYED:
			draw_line(a, b, border, 1.6)
			draw_line(Vector2(a.x, b.y), Vector2(b.x, a.y), border, 1.6)
