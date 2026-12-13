class_name MechAudioSettings
extends RefCounted

const DEFAULT_LEVELS := {&"Master": 0.8, &"Music": 0.65, &"Effects": 0.8, &"Interface": 0.8}

var levels := DEFAULT_LEVELS.duplicate()
var path: String


func _init(config_path := "user://audio.cfg") -> void:
	path = config_path


func load_levels() -> void:
	levels = DEFAULT_LEVELS.duplicate()
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return
	for bus in DEFAULT_LEVELS:
		var value: Variant = config.get_value("volume", bus, DEFAULT_LEVELS[bus])
		if (value is float or value is int) and is_finite(float(value)):
			levels[bus] = clampf(float(value), 0.0, 1.0)


func save() -> Error:
	var config := ConfigFile.new()
	for bus in DEFAULT_LEVELS:
		config.set_value("volume", bus, levels[bus])
	return config.save(path)
