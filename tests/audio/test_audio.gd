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
