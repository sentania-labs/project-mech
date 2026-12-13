class_name SelectionBoxOverlay
extends Control
## Draws the rubber-band box selection rectangle on the 2D HUD overlay.

var active := false
var box_rect := Rect2()

const FILL_COLOR := Color(0.32, 0.84, 0.72, 0.16)
const BORDER_COLOR := Color(0.45, 0.96, 0.82, 0.92)


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func set_box(is_active: bool, rect: Rect2 = Rect2()) -> void:
	active = is_active
	box_rect = rect.abs()
	queue_redraw()


func _draw() -> void:
	if not active or box_rect.size.x < 1.0 or box_rect.size.y < 1.0:
		return
	draw_rect(box_rect, FILL_COLOR, true)
	draw_rect(box_rect, BORDER_COLOR, false, 1.5)
