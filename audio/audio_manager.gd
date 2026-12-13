extends Node
## Scene-independent music, per-cue polyphony and the three submix buses.

## Capture tools use these before real-time voice limiting.
signal cue_requested(cue: String, point: Vector3, positional: bool)

const EFFECT_DIRECTORY := "res://audio/sfx"
const MAX_VOICES := 28
const UNIT_DISTANCE := 95.0
const PITCH_JITTER := 0.045
const GAIN_JITTER_DB := 1.7

var music: MechMusic
var output_enabled := true
var settings := MechAudioSettings.new()
var _clips: Dictionary = {}
var _voices: Dictionary = {}  # Player node -> cue
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	output_enabled = DisplayServer.get_name() != "headless"
	for bus in [&"Music", &"Effects", &"Interface"]:
		if AudioServer.get_bus_index(bus) == -1:
			AudioServer.add_bus()
			var index := AudioServer.bus_count - 1
			AudioServer.set_bus_name(index, bus)
			AudioServer.set_bus_send(index, &"Master")
	var limiter := AudioEffectHardLimiter.new()
	limiter.ceiling_db = -1.0
	AudioServer.add_bus_effect(0, limiter)
	settings.load_levels()
	for bus in settings.levels:
		set_level(bus, settings.levels[bus])

	for file in ResourceLoader.list_directory(EFFECT_DIRECTORY):
		if file.get_extension() != "wav":
			continue
		var basename := file.get_basename()
		var cue := basename.get_slice("__", 0)
		if not _clips.has(cue):
			_clips[cue] = []
		_clips[cue].append(EFFECT_DIRECTORY.path_join(file))
	for paths: Array in _clips.values():
		paths.sort()

	music = MechMusic.new()
	music.name = "MusicPlayer"
	music.output_enabled = output_enabled
	add_child(music)


func set_level(bus: StringName, level: float) -> void:
	var index := AudioServer.get_bus_index(bus)
	if not settings.levels.has(bus) or index < 0:
		return
	level = clampf(level, 0.0, 1.0)
	settings.levels[bus] = level
	AudioServer.set_bus_mute(index, level == 0.0)
	AudioServer.set_bus_volume_db(index, linear_to_db(maxf(level, 0.0001)))


func paths_for(cue: String) -> Array:
	return _clips.get(cue, [])


func voice_limit(cue: String) -> int:
	if cue.begins_with("step_"):
		return 3
	if cue.begins_with("fire_"):
		return 3
	if cue.begins_with("impact_"):
		return 4
	return 2


func distance_limit(cue: String) -> float:
	return 360.0 if cue.begins_with("step_") else 700.0


func base_gain_db(cue: String) -> float:
	if cue.begins_with("step_"):
		return -17.0
	if cue.begins_with("impact_"):
		return -15.0
	if cue.begins_with("ui_"):
		return -12.0
	if cue == "mech_destroyed" or cue.begins_with("battle_"):
		return -8.0
	return -11.0


func active_count(cue := "") -> int:
	return _voices.size() if cue.is_empty() else _voices.values().count(cue)


func play_world(cue: String, point: Vector3) -> bool:
	return _play(cue, point, true)


func play_interface(cue: String) -> bool:
	return _play(cue, Vector3.ZERO, false)


func _play(cue: String, point: Vector3, positional: bool) -> bool:
	var paths := paths_for(cue)
	if paths.is_empty():
		return false
	cue_requested.emit(cue, point, positional)
	if not output_enabled or active_count() >= MAX_VOICES or active_count(cue) >= voice_limit(cue):
		return false

	var player: Node
	if positional:
		var camera := get_viewport().get_camera_3d()
		if camera != null and camera.global_position.distance_to(point) >= distance_limit(cue):
			return false
		var spatial := AudioStreamPlayer3D.new()
		spatial.bus = &"Effects"
		spatial.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		spatial.unit_size = UNIT_DISTANCE
		spatial.max_distance = distance_limit(cue)
		spatial.max_db = 0.0
		spatial.attenuation_filter_cutoff_hz = 10000.0
		spatial.attenuation_filter_db = -12.0
		add_child(spatial)
		spatial.global_position = point
		player = spatial
	else:
		var ui := AudioStreamPlayer.new()
		ui.bus = &"Interface"
		add_child(ui)
		player = ui
	player.stream = load(paths[_rng.randi_range(0, paths.size() - 1)])
	player.volume_db = base_gain_db(cue) + _rng.randf_range(-GAIN_JITTER_DB, GAIN_JITTER_DB)
	player.pitch_scale = _rng.randf_range(1.0 - PITCH_JITTER, 1.0 + PITCH_JITTER)
	_voices[player] = cue
	player.finished.connect(_release.bind(player), CONNECT_ONE_SHOT)
	player.play()
	return true


func _release(player: Node) -> void:
	_voices.erase(player)
	player.queue_free()
