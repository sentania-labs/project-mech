extends SceneTree
## Record the cues produced by a real battle presentation at the simulation rate.
## godot --headless --path . --script tools/audio/record_battle.gd -- <log.json> [seed]

var _battle: Node3D
var _requests: Array[Dictionary] = []
var _music: Array[Dictionary] = []
var _catalog: Dictionary = {}


func _initialize() -> void:
	_record.call_deferred()


func _record() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		printerr("Pass an output JSON path after --")
		quit(1)
		return
	var seed_value := int(args[1]) if args.size() > 1 else 7
	_battle = (load("res://scenes/battle.tscn") as PackedScene).instantiate()
	_battle.autostart = false
	_battle.both_auto = true
	_battle.seed_value = seed_value
	root.add_child(_battle)
	root.get_node("GameAudio").cue_requested.connect(_on_cue)
	_battle.start()
	var runner: BattleRunner = _battle.runner
	runner.running = false
	_capture_music()
	while not runner.is_finished():
		runner.step_once()
		_battle._process(Battle.DT)
		_capture_music()
	var out := FileAccess.open(args[0], FileAccess.WRITE)
	if out == null:
		printerr("Cannot write ", args[0])
		quit(1)
		return
	var audio = root.get_node("GameAudio")
	out.store_string(JSON.stringify({
		"seed": seed_value, "result": runner.result, "cues": _requests, "music": _music,
		"catalog": _catalog, "levels": MechAudioSettings.DEFAULT_LEVELS,
		"max_voices": audio.MAX_VOICES, "unit_distance": audio.UNIT_DISTANCE,
		"pitch_jitter": audio.PITCH_JITTER, "gain_jitter_db": audio.GAIN_JITTER_DB,
		"fade_seconds": MechMusic.FADE_SECONDS, "music_db": MechMusic.LEVEL_DB,
	}, "\t"))
	out.close()
	print("%d audio requests, %.1f s simulated battle, seed %d" % [_requests.size(), runner.result.time, seed_value])
	_battle.queue_free()
	await process_frame
	await process_frame
	quit()


func _capture_music() -> void:
	var music: MechMusic = root.get_node("GameAudio").music
	if _music.is_empty() or _music[-1].state != music.state:
		_music.append({"time": _battle.runner.battle.time(), "state": music.state, "path": music.track_path})


func _on_cue(cue: String, point: Vector3, positional: bool) -> void:
	if not _catalog.has(cue):
		var audio = root.get_node("GameAudio")
		_catalog[cue] = {"files": audio.paths_for(cue), "limit": audio.voice_limit(cue),
			"range": audio.distance_limit(cue), "gain_db": audio.base_gain_db(cue)}
	var request := {"cue": cue, "time": _battle.runner.battle.time(), "positional": positional}
	if positional:
		var camera: Camera3D = _battle.command_screen.camera_rig.camera
		var offset := point - camera.global_position
		request["distance"] = offset.length()
		request["pan"] = offset.normalized().dot(camera.global_basis.x.normalized())
	_requests.append(request)
