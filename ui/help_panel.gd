class_name HelpPanel
extends PanelContainer
## Key help listing every control, toggled with F1. Hidden until the player
## asks for it.

const HELP_LINES := [
	"PAN            WASD / arrows / screen edges",
	"ROTATE         Q / E  or middle-drag (Shift: tilt)",
	"ZOOM           mouse wheel or + / -  (toward the cursor)",
	"SELECT         left-click, drag box, Shift+click adds, keys 1-4, or click a card",
	"FOCUS UNIT     double-click a squad card",
	"ORDERS         right-click ground: move, right-click enemy: attack, X: halt",
	"MINIMAP        left-click: move camera, right-click: move order",
	"PAUSE          Space (orders given while paused run on resume)",
	"SPEED          Shift+1: half    Shift+2: normal    Shift+3: double",
	"HELP           F1  (this panel)",
	"QUIT           Esc",
]


var _labels: Array[Label] = []


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.08, 0.10, 0.92)
	style.border_color = Color(0.34, 0.44, 0.52, 0.95)
	style.set_border_width_all(1)
	style.set_corner_radius_all(3)
	style.content_margin_left = 16.0
	style.content_margin_right = 16.0
	style.content_margin_top = 10.0
	style.content_margin_bottom = 10.0
	add_theme_stylebox_override("panel", style)
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 4)
	add_child(box)
	var title := Label.new()
	title.text = "CONTROLS  (F1 to hide)"
	title.add_theme_color_override("font_color", Color(0.64, 0.92, 0.88))
	box.add_child(title)
	_labels.append(title)
	for line: String in HELP_LINES:
		var lbl := Label.new()
		lbl.text = line
		lbl.add_theme_color_override("font_color", Color(0.86, 0.90, 0.94))
		box.add_child(lbl)
		_labels.append(lbl)
	apply_scale(1.0)


func apply_scale(scale_factor: float) -> void:
	var ui_scale := clampf(scale_factor, 1.0, 2.5)
	var px := maxi(12, roundi(13.0 * ui_scale))
	for lbl: Label in _labels:
		lbl.add_theme_font_size_override("font_size", px)


func toggle() -> void:
	visible = not visible
