class_name HelpPanel
extends PanelContainer
## Key help listing every control, toggled with F1. Hidden until the player
## asks for it. Two aligned columns (key, description), so the values do not
## zigzag in a proportional font.

## Each entry: {key, text, lan (shown only in a LAN game), solo (replaces
## the default line in a LAN game)}. Speed stays Shift+1/2/3 everywhere:
## plain 1-4 select squad slots.
const HELP_ROWS: Array[Dictionary] = [
	{"key": "PAN", "text": "WASD / arrows / screen edges"},
	{"key": "ROTATE", "text": "Q / E  or middle-drag (Shift: tilt)"},
	{"key": "ZOOM", "text": "mouse wheel or + / -  (toward the cursor)"},
	{"key": "SELECT", "text": "left-click, drag box, Shift+click adds, keys 1-4, or click a card"},
	{"key": "FOCUS UNIT", "text": "double-click a squad card"},
	{"key": "ORDERS", "text": "right-click ground: move, right-click enemy: attack, X: halt (again: cease fire)"},
	{"key": "PACE", "text": "T: together, walking    R: together, running    F: own speed"},
	{"key": "MINIMAP", "text": "left-click: move camera, right-click: move order"},
	{"key": "PAUSE", "text": "Space (orders given while paused run on resume)", "lan": true},
	{"key": "SPEED", "text": "Shift+1: half    Shift+2: normal    Shift+3: double"},
	{"key": "HELP", "text": "F1  (this panel)"},
	{"key": "QUIT", "text": "Esc"},
]

## The LAN game's own pause lines replace the offline ones.
const HELP_ROWS_LAN: Array[Dictionary] = [
	{"key": "PAN", "text": "WASD / arrows / screen edges"},
	{"key": "ROTATE", "text": "Q / E  or middle-drag (Shift: tilt)"},
	{"key": "ZOOM", "text": "mouse wheel or + / -  (toward the cursor)"},
	{"key": "SELECT", "text": "left-click, drag box, Shift+click adds, keys 1-4, or click a card"},
	{"key": "FOCUS UNIT", "text": "double-click a squad card"},
	{"key": "ORDERS", "text": "right-click ground: move, right-click enemy: attack, X: halt (again: cease fire)"},
	{"key": "PACE", "text": "T: together, walking    R: together, running    F: own speed"},
	{"key": "MINIMAP", "text": "left-click: move camera, right-click: move order"},
	{"key": "PAUSE", "text": "Space or P (both players see the pause; orders wait until it ends)"},
	{"key": "SPEED", "text": "fixed in a LAN game"},
	{"key": "HELP", "text": "F1  (this panel)"},
	{"key": "QUIT", "text": "Esc"},
]


var _key_labels: Array[Label] = []
var _text_labels: Array[Label] = []
var _title: Label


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
	_title = Label.new()
	_title.text = "CONTROLS  (F1 to hide)"
	_title.add_theme_color_override("font_color", Color(0.64, 0.92, 0.88))
	box.add_child(_title)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grid.add_theme_constant_override("h_separation", 18)
	grid.add_theme_constant_override("v_separation", 4)
	box.add_child(grid)
	_fill(grid, HELP_ROWS)
	apply_scale(1.0)


## Swap the row set (offline vs LAN) and re-lay the grid.
## Swap the row set (offline vs LAN) and re-lay the grid. The old labels are
## freed here, not just detached: a detached Label keeps its RIDs until the
## object itself is freed.
func set_rows(rows: Array) -> void:
	for l: Label in _key_labels:
		l.get_parent().remove_child(l)
		l.free()
	for l: Label in _text_labels:
		l.get_parent().remove_child(l)
		l.free()
	_key_labels.clear()
	_text_labels.clear()
	var grid := _title.get_parent().get_child(1) as GridContainer
	_fill(grid, rows)
	queue_sort()


func _fill(grid: GridContainer, rows: Array) -> void:
	for row: Dictionary in rows:
		var key_lbl := Label.new()
		key_lbl.text = String(row.get("key", ""))
		key_lbl.add_theme_color_override("font_color", Color(0.55, 0.85, 0.82))
		grid.add_child(key_lbl)
		_key_labels.append(key_lbl)
		var txt_lbl := Label.new()
		txt_lbl.text = String(row.get("text", ""))
		txt_lbl.add_theme_color_override("font_color", Color(0.86, 0.90, 0.94))
		grid.add_child(txt_lbl)
		_text_labels.append(txt_lbl)


func apply_scale(scale_factor: float) -> void:
	var ui_scale := clampf(scale_factor, 1.0, 2.5)
	var px := maxi(12, roundi(13.0 * ui_scale))
	for lbl: Label in _key_labels:
		lbl.add_theme_font_size_override("font_size", px)
	for lbl: Label in _text_labels:
		lbl.add_theme_font_size_override("font_size", px)
	_title.add_theme_font_size_override("font_size", px + 1)


func toggle() -> void:
	visible = not visible