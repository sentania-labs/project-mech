extends AcceptDialog

var _dirty := false


func _ready() -> void:
	title = "Sound"
	ok_button_text = "Done"
	exclusive = true
	min_size = Vector2i(330, 195)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 10)
	add_child(rows)
	for bus in MechAudioSettings.DEFAULT_LEVELS:
		var row := HBoxContainer.new()
		rows.add_child(row)
		var label := Label.new()
		label.custom_minimum_size.x = 82
		label.text = bus
		row.add_child(label)
		var slider := HSlider.new()
		slider.name = String(bus) + "Volume"
		slider.max_value = 100.0
		slider.step = 1.0
		slider.value = roundf(GameAudio.settings.levels[bus] * 100.0)
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.accessibility_name = String(bus) + " volume"
		row.add_child(slider)
		var percent := Label.new()
		percent.custom_minimum_size.x = 42
		percent.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		percent.text = "%d%%" % slider.value
		row.add_child(percent)
		slider.value_changed.connect(_on_level.bind(bus, percent))
	visibility_changed.connect(_save_if_hidden)


func _on_level(value: float, bus: StringName, percent: Label) -> void:
	GameAudio.set_level(bus, value / 100.0)
	percent.text = "%d%%" % value
	_dirty = true


func _save_if_hidden() -> void:
	if _dirty and not visible:
		_dirty = GameAudio.settings.save() != OK
		if _dirty:
			push_warning("Could not save sound settings.")
