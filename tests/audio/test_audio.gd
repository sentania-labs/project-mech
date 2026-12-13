extends TestCase


func test_event_variations_are_imported() -> void:
	var data := preload("res://data/loader.gd").load_all()
	for weapon in data.weapons:
		var event := {"type": "weapon_fired", "weapon": weapon}
		_check_streams(BattleAudio.event_cue(event), 2)
	for unit_class in ["light", "medium", "heavy", "assault"]:
		for wet in [false, true]:
			_check_streams(BattleAudio.step_cue(unit_class, wet), 3)
	var variants := {
		"hit": 3, "shot_missed": 3, "part_destroyed": 2, "unit_destroyed": 1,
		"overheated": 1, "heat_level": 1,
	}
	for type in variants:
		_check_streams(BattleAudio.event_cue({"type": type, "rising": true, "threshold": 0.75}), variants[type])
	check_eq(BattleAudio.event_cue({"type": "heat_level", "rising": false, "threshold": 0.75}), "")
	check_eq(BattleAudio.event_cue({"type": "heat_level", "rising": true, "threshold": 1.0}), "")
	check_eq(BattleAudio.event_cue({"type": "shot_landed"}), "", "a hit produces one impact")
	for cue in ["ui_select", "ui_order_given", "ui_order_refused", "battle_start", "battle_victory", "battle_defeat"]:
		_check_streams(cue, 1)


func _check_streams(cue: String, expected: int) -> void:
	var paths := GameAudio.paths_for(cue)
	check_eq(paths.size(), expected, cue)
	for path in paths:
		var clip := load(path) as AudioStreamWAV
		check(clip != null and clip.get_length() > 0.0, path)


func test_world_voice_limit_and_recovery() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var was_enabled := GameAudio.output_enabled
	GameAudio.output_enabled = true
	var cue := "fire_filament_beam"
	var limit := GameAudio.voice_limit(cue)
	for i in limit:
		check(GameAudio.play_world(cue, Vector3(i, 0, 0)), "voice %d was admitted" % i)
	check(not GameAudio.play_world(cue, Vector3.ZERO), "excess voice refused")
	check_eq(GameAudio.active_count(cue), limit)
	await tree.create_timer(0.8).timeout
	check_eq(GameAudio.active_count(cue), 0, "finished voices released")
	check(GameAudio.play_world(cue, Vector3.ZERO), "new voice admitted after completion")
	await tree.create_timer(0.8).timeout
	GameAudio.output_enabled = was_enabled


func test_global_voice_limit() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var was_enabled := GameAudio.output_enabled
	GameAudio.output_enabled = true
	var added := 0
	for cue in GameAudio._clips:
		for i in GameAudio.voice_limit(cue):
			if GameAudio.play_world(cue, Vector3.ZERO):
				added += 1
	check_eq(added, GameAudio.MAX_VOICES)
	check_eq(GameAudio.active_count(), GameAudio.MAX_VOICES)
	await tree.create_timer(2.6).timeout
	check_eq(GameAudio.active_count(), 0)
	GameAudio.output_enabled = was_enabled


func test_music_picks_tracks_and_crossfades() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var music := MechMusic.new()
	tree.root.add_child(music)
	music._tracks = {"menu": ["menu_placeholder.wav"], "battle": ["battle_placeholder.wav"]}
	music.set_state("menu")
	var menu := music.track_path
	check_eq(menu.get_file(), "menu_placeholder.wav")
	music._process(MechMusic.FADE_SECONDS)
	music.set_state("battle")
	var battle := music.track_path
	check_eq(battle.get_file(), "battle_placeholder.wav")
	music._process(MechMusic.FADE_SECONDS * 0.5)
	check_eq(music._players[menu].gain, 0.5, "menu fades down")
	check_eq(music._players[battle].gain, 0.5, "battle fades up")
	music.set_state("battle_intense")
	check_eq(music.track_path, battle, "intense uses battle when the optional track is absent")
	music._process(MechMusic.FADE_SECONDS * 0.5)
	check(not music._players.has(menu), "old voice removed")
	check_eq(music._players[battle].gain, 1.0)
	music.set_state("victory")
	check_eq(music.track_path, "", "optional victory music can be absent")
	music._process(MechMusic.FADE_SECONDS)
	check(music._players.is_empty())
	music.set_state("defeat")
	check_eq(music.track_path, "", "optional defeat music can be absent")
	music._tracks["battle_intense"] = ["battle_placeholder.wav"]
	music._tracks["victory"] = ["menu_placeholder.wav"]
	music._tracks["defeat"] = ["battle_placeholder.wav"]
	music.set_state("battle_intense")
	check_eq(music.track_path, battle, "intense selects its own track when present")
	music.set_state("victory")
	check_eq(music.track_path, menu, "victory selects its own track")
	music.set_state("defeat")
	check_eq(music.track_path, battle, "defeat selects its own track")
	music.set_state("")
	music._process(MechMusic.FADE_SECONDS)
	music.free()


func test_levels_save_load_and_reset_to_defaults() -> void:
	var path := "user://audio-test-%d.cfg" % OS.get_process_id()
	var settings := MechAudioSettings.new(path)
	settings.levels = {&"Master": 1.0, &"Music": 0.0, &"Effects": 0.42, &"Interface": 0.68}
	check_eq(settings.save(), OK)
	var reloaded := MechAudioSettings.new(path)
	reloaded.load_levels()
	check_eq(reloaded.levels, settings.levels)
	var config := ConfigFile.new()
	config.set_value("volume", "Music", -2.0)
	config.set_value("volume", "Effects", 4.0)
	config.set_value("volume", "Interface", "invalid")
	check_eq(config.save(path), OK)
	reloaded.load_levels()
	check_eq(reloaded.levels, {&"Master": 0.8, &"Music": 0.0, &"Effects": 1.0, &"Interface": 0.8})
	check_eq(DirAccess.remove_absolute(path), OK)
	reloaded.load_levels()
	check_eq(reloaded.levels, MechAudioSettings.DEFAULT_LEVELS)


func test_sound_button_opens_and_saves_all_bus_controls() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var menu := (load("res://scenes/main_menu.tscn") as PackedScene).instantiate()
	tree.root.add_child(menu)
	var saved_path := GameAudio.settings.path
	var saved_levels := GameAudio.settings.levels.duplicate()
	var path := "user://audio-panel-test-%d.cfg" % OS.get_process_id()
	GameAudio.settings.path = path
	for button in menu.find_children("*", "Button", true, false):
		if button.text == "Sound":
			button.pressed.emit()
			break
	var panel: AcceptDialog = menu.get("_sound_panel")
	check(panel != null and panel.visible, "Sound opens the panel")
	if panel != null:
		var percent := 0
		for bus in MechAudioSettings.DEFAULT_LEVELS:
			var slider := panel.find_child(String(bus) + "Volume", true, false) as HSlider
			check(slider != null, String(bus))
			if slider != null:
				slider.value = percent
				percent += 20
		panel.hide()
		for bus in MechAudioSettings.DEFAULT_LEVELS:
			var index := AudioServer.get_bus_index(bus)
			check(index >= 0, String(bus) + " bus exists")
		check(AudioServer.is_bus_mute(0), "Master slider mutes the master bus")
		check(is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index(&"Music")),
			linear_to_db(0.2)), "Music slider affects the live bus")
		var saved := MechAudioSettings.new(path)
		saved.load_levels()
		check_eq(saved.levels, {&"Master": 0.0, &"Music": 0.2, &"Effects": 0.4, &"Interface": 0.6})
		check_eq(DirAccess.remove_absolute(path), OK)
	GameAudio.settings.path = saved_path
	for bus in saved_levels:
		GameAudio.set_level(bus, saved_levels[bus])
	menu.free()


func test_commands_request_selection_acceptance_and_refusal() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var battle := (load("res://scenes/battle.tscn") as PackedScene).instantiate()
	battle.autostart = false
	tree.root.add_child(battle)
	battle.start()
	battle.runner.running = false
	var cues: Array[String] = []
	var listener := func(cue: String, _at: Vector3, positional: bool) -> void:
		if not positional:
			cues.append(cue)
	GameAudio.cue_requested.connect(listener)

	var stop := InputEventKey.new()
	stop.keycode = KEY_X
	stop.pressed = true
	battle.command_screen.handle_input(stop)
	battle.command_screen.select_squad_slot(1)
	battle.command_screen.handle_input(stop)
	check_eq(cues, ["ui_order_refused", "ui_select", "ui_order_given"])

	GameAudio.cue_requested.disconnect(listener)
	battle.free()


func test_placeholder_drone_levels_across_playback_loop() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var music := MechMusic.new()
	tree.root.add_child(music)
	music._tracks = {"menu": ["menu_placeholder.wav"], "battle": ["battle_placeholder.wav"]}
	for key in ["menu", "battle"]:
		music.set_state(key)
		var player: AudioStreamPlayer = music._players[music.track_path].player
		var stream := player.stream as AudioStreamWAV
		check_eq(stream.loop_mode, AudioStreamWAV.LOOP_FORWARD, key)
		check_eq(stream.format, AudioStreamWAV.FORMAT_16_BITS, key)
		check(not stream.stereo, key + " loop fixture is mono")
		var pcm := stream.data
		var frames := pcm.size() >> 1
		check_eq(stream.loop_begin, 0, key)
		check_eq(stream.loop_end, frames, key)
		var window := int(stream.mix_rate * 0.1)
		var average := _loop_rms(pcm, 0, frames, frames)
		var before := _loop_rms(pcm, frames - window, window, frames)
		var across := _loop_rms(pcm, frames - (window >> 1), window, frames)
		var after := _loop_rms(pcm, 0, window, frames)
		check(average > 0.0 and minf(before, after) >= average * 0.75 and across >= average * 0.85,
			"%s loop RMS before/across/after %.4f / %.4f / %.4f, average %.4f" %
			[key, before, across, after, average])
		var join_step := absf(pcm.decode_s16(0) - pcm.decode_s16(pcm.size() - 2)) / 32768.0
		check(join_step <= 0.01, "%s loop sample step %.4f FS" % [key, join_step])
		music.set_state("")
		music._process(MechMusic.FADE_SECONDS)
	music.free()


func _loop_rms(pcm: PackedByteArray, first_frame: int, count: int, loop_frames: int) -> float:
	var sum := 0.0
	for i in count:
		var sample := pcm.decode_s16(2 * posmod(first_frame + i, loop_frames)) / 32768.0
		sum += sample * sample
	return sqrt(sum / count)


func test_small_battle_starts_with_regular_music() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var data := preload("res://data/loader.gd").load_all()
	var runner := BattleRunner.new()
	runner.running = false
	runner.battle = Battle.new(7, data.weapons)
	for side in [1, 2]:
		for weight in ["light", "medium"]:
			runner.battle.add_unit(data.units["%s_0%d" % [weight, side]], side, Vector2.ZERO)
	var audio := BattleAudio.new()
	runner.add_child(audio)
	tree.root.add_child(runner)
	audio.setup(runner, null, {}, 1)
	var no_events: Array[Dictionary] = []

	runner.stepped.emit(no_events)
	check_eq(GameAudio.music.state, "battle", "four starting units")
	audio._shot_pressure = 14.0
	runner.stepped.emit(no_events)
	check_eq(GameAudio.music.state, "battle_intense", "sustained fire with all units standing")
	audio._shot_pressure = 0.0
	runner.stepped.emit(no_events)
	check_eq(GameAudio.music.state, "battle", "pressure lets up")
	runner.battle.units[0].destroyed = true
	runner.stepped.emit(no_events)
	check_eq(GameAudio.music.state, "battle", "three of four units remain")
	runner.battle.units[2].destroyed = true
	runner.stepped.emit(no_events)
	check_eq(GameAudio.music.state, "battle_intense", "half the initial roster remains")
	runner.free()


func test_battle_hit_falls_off_at_real_camera_zooms() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var was_enabled := GameAudio.output_enabled
	GameAudio.output_enabled = false
	var random_state: int = GameAudio._rng.state
	var battle := (load("res://scenes/battle.tscn") as PackedScene).instantiate()
	battle.autostart = false
	tree.root.add_child(battle)
	battle.start()
	GameAudio.output_enabled = true
	battle.set_process(false)
	var runner: BattleRunner = battle.runner
	runner.running = false
	var rig: CameraRig = battle.command_screen.camera_rig
	var target := runner.battle.get_unit(1)

	var bus := AudioServer.get_bus_index(&"Effects")
	var capture := AudioEffectCapture.new()
	capture.buffer_length = 1.0
	AudioServer.add_bus_effect(bus, capture)
	var peak_db: Array[float] = []
	# Two real zooms inside the audible range: the distance limit culls a
	# cue entirely past it, so the far end of this test must stay within
	# 700 m of the hit. The battle's full far view is a framing test, not
	# an audio one.
	for zoom in [rig.zoom_distance, minf(battle.FOLLOW_MAX_ZOOM, 300.0)]:
		rig.set_zoom_distance(zoom)
		await tree.physics_frame
		capture.clear_buffer()
		GameAudio._rng.state = random_state
		runner.battle.damage_location(target, "torso", 1.0)
		runner.stepped.emit(runner.battle.take_events())
		check_eq(GameAudio.active_count("impact_armour"), 1, "a real hit plays through the bridge")
		# Scene time can run ahead of playback after battle setup. Wait for
		# the voice's finished signal to release it before changing the zoom.
		while GameAudio.active_count("impact_armour") > 0:
			await tree.process_frame
		var peak := 0.0
		for frame in capture.get_buffer(capture.get_frames_available()):
			peak = maxf(peak, maxf(absf(frame.x), absf(frame.y)))
		peak_db.append(linear_to_db(peak))
	AudioServer.remove_bus_effect(bus, AudioServer.get_bus_effect_count(bus) - 1)
	print("Battle impact peak at spawn and maximum zoom: %.2f, %.2f dBFS" % [peak_db[0], peak_db[1]])
	check(peak_db[1] > -60.0 and peak_db[0] - peak_db[1] >= 3.0,
		"expected audible falloff from spawn to maximum zoom, measured %.2f and %.2f dBFS" %
		[peak_db[0], peak_db[1]])

	var step_cue := "step_heavy_ground"
	var beyond_range := rig.camera.global_position + Vector3.RIGHT * (GameAudio.distance_limit(step_cue) + 1.0)
	check(not GameAudio.play_world(step_cue, beyond_range), "out-of-range footstep is culled")
	GameAudio._rng.state = random_state
	GameAudio.output_enabled = was_enabled
	battle.free()
