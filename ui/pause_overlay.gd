class_name PauseOverlay
extends Control
## Big, obvious "PAUSED" label shown while the battle clock is paused.
## Purely decorative: it never takes mouse input. The label centres over the
## 3D play area (the viewport minus the command bar the host supplies), so
## it is fully on screen and clear of both the status line above and the
## cards below, at any viewport size.

signal toggle_requested()


const BAR_HEIGHT_FALLBACK := CommandBar.BASE_BAR_HEIGHT

var _label: Label
var _subtitle: Label
var _box: VBoxContainer
var _bar_height := BAR_HEIGHT_FALLBACK


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	_box = VBoxContainer.new()
	_box.name = "PausedBox"
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_box.add_theme_constant_override("separation", 6)
	add_child(_box)
	_label = Label.new()
	_label.name = "PausedLabel"
	_label.text = "PAUSED"
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.add_theme_font_size_override("font_size", 56)
	_label.add_theme_color_override("font_color", Color(1.0, 0.93, 0.72, 0.95))
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_label.add_theme_constant_override("outline_size", 8)
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_child(_label)
	_subtitle = Label.new()
	_subtitle.name = "PausedSubtitle"
	_subtitle.text = "Space to resume"
	_subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_subtitle.add_theme_font_size_override("font_size", 18)
	_subtitle.add_theme_color_override("font_color", Color(0.92, 0.92, 0.88, 0.9))
	_subtitle.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	_subtitle.add_theme_constant_override("outline_size", 5)
	_subtitle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_child(_subtitle)
	_apply_bounds()


## The host (battle scene or CommandScreen) keeps this at the command bar's
## height so the label centres over what the player can actually see.
func set_bar_height(h: float) -> void:
	if h < 0.0 or absf(h - _bar_height) < 0.5:
		return
	_bar_height = h
	_apply_bounds()


func _apply_bounds() -> void:
	var vp := get_viewport()
	var vp_h := vp.get_visible_rect().size.y if vp != null else 720.0
	_box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_box.offset_bottom = -maxf(_bar_height, 0.0)


func set_paused(paused: bool) -> void:
	visible = paused