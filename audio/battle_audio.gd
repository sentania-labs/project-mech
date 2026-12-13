class_name BattleAudio
extends Node

const WARNING_INTERVAL := 7.0

var runner: BattleRunner
var effects: WeaponEffects
var _warning_after: Dictionary = {}
var _starting_units := 0
var _shot_pressure := 0.0
var _intense := false


func setup(battle_runner: BattleRunner, weapon_effects: WeaponEffects, displays: Dictionary,
		listener_side: int) -> void:
	runner = battle_runner
	effects = weapon_effects
	_starting_units = runner.battle.units.size()
	for display: MechDisplay in displays.values():
		if display.walker != null:
			display.walker.step_landed.connect(_on_plant.bind(display))
	runner.stepped.connect(_on_events)
	runner.finished.connect(_on_finished.bind(listener_side))
	GameAudio.music.set_state("battle")
	GameAudio.play_interface("battle_start")


static func step_cue(weight: String, wet: bool) -> String:
	var group := "heavy" if weight == "assault" else weight
	return "step_%s_%s" % [group, "water" if wet else "ground"]


static func event_cue(event: Dictionary) -> String:
	match event.type:
		"weapon_fired":
			return "fire_" + String(event.weapon)
		"hit":
			return "impact_armour"
		"shot_missed":
			return "impact_ground"
		"part_destroyed":
			return "part_destroyed"
		"unit_destroyed":
			return "mech_destroyed"
		"heat_level":
			if event.rising and float(event.threshold) >= 0.75 and float(event.threshold) < 1.0:
				return "overheat_warning"
		"overheated":
			return "overheat_shutdown"
	return ""


func _on_plant(_leg: String, _from: Vector3, to: Vector3, display: MechDisplay) -> void:
	if runner.is_finished() or runner.battle.get_unit(display.unit_id).destroyed:
		return
	var depth := float(runner.ground.water_depth_at(to.x, to.z))
	GameAudio.play_world(step_cue(display.unit_class, depth > 0.05), to + Vector3.UP * depth)


func _on_events(events: Array[Dictionary]) -> void:
	_shot_pressure *= exp(-Battle.DT / 3.0)
	for i in events.size():
		var event := events[i]
		var cue := event_cue(event)
		if cue.is_empty():
			continue
		var point: Vector3
		match event.type:
			"weapon_fired":
				point = effects.muzzle(event.unit, event.mount)
				_shot_pressure += 1.0
			"shot_missed":
				point = effects.miss_point(event.unit, event.target, effects.shot_index(events, i))
			"hit", "part_destroyed":
				point = effects.target_point(event.unit, event.location)
			"unit_destroyed":
				var unit := runner.battle.get_unit(event.unit)
				point = runner.display_position(unit)
			"heat_level":
				var time := runner.battle.time()
				if time < float(_warning_after.get(event.unit, 0.0)):
					continue
				_warning_after[event.unit] = time + WARNING_INTERVAL
				point = effects.target_point(event.unit, "torso")
			"overheated":
				point = effects.target_point(event.unit, "torso")
		GameAudio.play_world(cue, point)

	var standing := BattleRunner.Skirmish.alive(runner.battle, 1) + BattleRunner.Skirmish.alive(runner.battle, 2)
	var low_survivors := standing <= 4 and standing * 2 <= _starting_units
	var intense := low_survivors or _shot_pressure >= (6.0 if _intense else 13.0)
	if intense != _intense:
		_intense = intense
		GameAudio.music.set_state("battle_intense" if intense else "battle")


func _on_finished(result: Dictionary, listener_side: int) -> void:
	if result.winner == 0:
		GameAudio.music.set_state("")
		return
	var state := "victory" if result.winner == listener_side else "defeat"
	GameAudio.music.set_state(state)
	GameAudio.play_interface("battle_" + state)
