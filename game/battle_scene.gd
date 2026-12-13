extends Node3D
## scenes/battle.tscn: the playable battle. Terrain, the eight units on it,
## the battle stepping at its fixed rate, the command screen for the player's
## side, auto orders for the other side, weapon effects and a result panel.
##
## Start options (after `--` on the command line, or environment variables):
##   --side=2   / BATTLE_SIDE=2   play side two instead of side one
##   --auto     / BATTLE_AUTO=1   both sides on auto orders, camera follows
##   --seed=N   / BATTLE_SEED=N   battle seed

const FOLLOW_MIN_ZOOM := 50.0
## Opening view of the player's squad.
const SPAWN_FOCUS_BACK := 25.0
const SPAWN_ZOOM := 125.0
const SPAWN_PITCH := 42.0
## The follow camera blends from "both of the fighting pair, seen side on"
## (closer than FOLLOW_NEAR) to "behind side one's unit, its target ahead"
## (farther than FOLLOW_FAR), so a pair closing in never makes it jump.
const FOLLOW_NEAR := 250.0
const FOLLOW_FAR := 400.0
## How fast the follow camera eases toward its aim (per second).
const FOLLOW_EASE := 1.3
const FOLLOW_MAX_ZOOM := 230.0

@export var player_side := 1
@export var both_auto := false
@export var seed_value := 7
## Build and run on _ready. Tests turn this off and call start() themselves.
@export var autostart := true
## LAN game: the LanHost or LanClient (net/) that owns the connection. Set
## before start(); it supplies the runner and command sink and sets the side.
var lan: LanPeer = null

var runner: BattleRunner
var view: BattleUnitView
var sink: CommandSink
var command_screen: CommandScreen
var effects: WeaponEffects
var displays: Dictionary = {}  # unit id -> MechDisplay
var wreck_root: Node3D
var result_panel: ResultPanel
var _status: Label
var _minimap: Minimap
var _follow_ready := false


func _ready() -> void:
	if autostart:
		read_options(OS.get_cmdline_user_args())
		start()


func read_options(args: PackedStringArray) -> void:
	var env_side := OS.get_environment("BATTLE_SIDE")
	if env_side in ["1", "2"]:
		player_side = int(env_side)
	if OS.get_environment("BATTLE_AUTO") == "1":
		both_auto = true
	if OS.get_environment("BATTLE_SEED").is_valid_int():
		seed_value = int(OS.get_environment("BATTLE_SEED"))
	for a in args:
		if a == "--auto":
			both_auto = true
		elif a.begins_with("--side=") and a.trim_prefix("--side=") in ["1", "2"]:
			player_side = int(a.trim_prefix("--side="))
		elif a.begins_with("--seed=") and a.trim_prefix("--seed=").is_valid_int():
			seed_value = int(a.trim_prefix("--seed="))


func start() -> void:
	if lan != null:
		player_side = lan.side
		seed_value = lan.seed_value
		both_auto = false
	runner = BattleRunner.new() if lan == null else lan.make_runner()
	runner.name = "BattleRunner"
	# Step the battle before anything reads it this frame.
	runner.process_priority = -10
	add_child(runner)
	var auto: Array[int] = [1, 2]
	if not both_auto:
		auto = [3 - player_side]
	if lan != null:
		auto = []
	if not runner.setup(seed_value, auto, TerrainGround.new()):
		return

	view = BattleUnitView.new(runner, player_side)
	# In auto mode nobody commands: the sink accepts no side.
	sink = BattleCommandSink.new(runner, 0 if both_auto else player_side) if lan == null else lan.make_sink(runner)

	wreck_root = Node3D.new()
	wreck_root.name = "Wreckage"
	add_child(wreck_root)
	var units_root := Node3D.new()
	units_root.name = "Units"
	add_child(units_root)
	effects = WeaponEffects.new()
	effects.name = "WeaponEffects"
	effects.runner = runner
	add_child(effects)

	command_screen = preload("res://audio/sound_command_screen.gd").new()
	command_screen.name = "CommandScreen"
	add_child(command_screen)
	# In auto mode the screen gets no sink: it shows state but confirms no orders.
	command_screen.setup(view, null if both_auto else sink, runner.ground)

	for u in runner.battle.units:
		var d := MechDisplay.new()
		units_root.add_child(d)
		d.setup(u, runner.ground, wreck_root)
		d.update_from(u, runner.display_position(u), runner.display_heading(u), 0.0)
		displays[u.id] = d
		view.heights[u.id] = d.height
		command_screen.register_unit_visual(u.id, d.body)
	effects.displays = displays
	runner.stepped.connect(effects.on_events)
	runner.finished.connect(_on_finished)

	_setup_camera()
	_build_hud()
	var audio := BattleAudio.new()
	add_child(audio)
	audio.setup(runner, effects, displays, player_side)
	if lan != null:
		lan.attach(self)


func _setup_camera() -> void:
	var rig := command_screen.camera_rig
	rig.ground = runner.ground
	rig.bounds_min = Vector2(-480.0, -480.0)
	rig.bounds_max = Vector2(480.0, 480.0)
	rig.max_zoom = FOLLOW_MAX_ZOOM
	rig.camera.far = 2500.0
	var squad := view.get_squad_ids()
	var centre := Vector2.ZERO
	for uid in squad:
		centre += runner.battle.get_unit(uid).position
	centre /= maxi(1, squad.size())
	# Look from behind the squad toward the enemy. Aim a little behind the
	# squad: nearer points show lower on screen, and the command bar covers
	# the bottom third, so this puts the squad in the open middle.
	var enemy_centre: Vector2 = Deployment.LINE_CENTRE[3 - player_side]
	rig.rotation.y = SimUnit.heading_toward(enemy_centre - centre)
	rig.set_focus(centre - (enemy_centre - centre).normalized() * SPAWN_FOCUS_BACK)
	rig.set_zoom_distance(SPAWN_ZOOM)
	rig.set_pitch_deg(SPAWN_PITCH)


func _build_hud() -> void:
	_status = Label.new()
	_status.name = "BattleStatus"
	_status.position = Vector2(14, 10)
	_status.add_theme_font_size_override("font_size", 15)
	_status.add_theme_color_override("font_color", Color(0.9, 0.93, 0.96))
	_status.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_status.add_theme_constant_override("outline_size", 5)
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	command_screen.hud_root.add_child(_status)

	var bar := command_screen.command_bar
	if bar.map_label != null:
		bar.map_label.visible = false
	_minimap = Minimap.new()
	_minimap.name = "Minimap"
	_minimap.runner = runner
	_minimap.player_side = player_side
	_minimap.camera_rig = command_screen.camera_rig
	bar.map_panel.add_child(_minimap)

	result_panel = ResultPanel.new()
	result_panel.name = "ResultPanel"
	result_panel.visible = false
	command_screen.hud_root.add_child(result_panel)


func _process(delta: float) -> void:
	if runner == null or runner.battle == null:
		return
	for u in runner.battle.units:
		var d: MechDisplay = displays[u.id]
		d.engaged = MechDisplay.is_engaging(runner.battle, u)
		d.update_from(u, runner.display_position(u), runner.display_heading(u), delta)
	if both_auto:
		_follow_action(delta)
	_update_status()


func _update_status() -> void:
	if _status == null:
		return
	var t := runner.battle.time()
	var mode := "AUTO BATTLE (both sides on auto orders)" if both_auto else \
		"You command side %s" % ("one" if player_side == 1 else "two")
	if lan != null:
		mode = lan.mode_text()
	_status.text = "%s   %02d:%02d   side one %d standing   side two %d standing" % [mode,
		int(t) / 60, int(t) % 60, BattleRunner.Skirmish.alive(runner.battle, 1),
		BattleRunner.Skirmish.alive(runner.battle, 2)]
	if not both_auto:
		_status.text += "\nSelect: click / drag / 1-4   Right-click: move or attack   X: halt   " + \
			"Pan: WASD   Rotate: Q/E   Zoom: wheel   Esc: quit" + ("   P: pause" if lan != null else "")


## Camera for auto mode: frame the closest pair of enemies (where the fight
## is), eased so switching pairs pans smoothly. While they are still far
## apart, stay with side one's unit of that pair, looking toward the enemy.
func _follow_action(delta: float) -> void:
	var rig := command_screen.camera_rig
	var best_d := INF
	var a := Vector2.ZERO
	var b := Vector2.ZERO
	for u in runner.battle.units:
		if u.destroyed or u.side != 1:
			continue
		for e in runner.battle.units:
			if e.destroyed or e.side != 2:
				continue
			var d := u.position.distance_to(e.position)
			if d < best_d:
				best_d = d
				a = runner.display_xz(u)
				b = runner.display_xz(e)
	if best_d == INF:
		return
	# Look across the pair so the two units spread left and right on screen,
	# clear of the command bar at the bottom.
	var aim := follow_aim(a, b, rig.rotation.y)
	var centre: Vector2 = aim.centre
	var zoom: float = aim.zoom
	var yaw: float = aim.yaw
	var k := 1.0 if not _follow_ready else clampf(delta * FOLLOW_EASE, 0.0, 1.0)
	_follow_ready = true
	rig.set_focus(Vector2(rig.position.x, rig.position.z).lerp(centre, k))
	rig.set_zoom_distance(lerpf(rig.zoom_distance, zoom, k))
	rig.rotation.y = lerp_angle(rig.rotation.y, yaw, k * 0.5)
	rig.rotate_yaw(0.0)


## Where the follow camera aims for the pair side one unit `a`, side two
## unit `b`: {centre, zoom, yaw}. `current_yaw` picks which side to view the
## pair from (the nearer one, so a new pair never swings the view round).
static func follow_aim(a: Vector2, b: Vector2, current_yaw: float) -> Dictionary:
	var d := a.distance_to(b)
	var dir := (b - a).normalized() if d > 0.01 else Vector2(0, -1)
	var along := SimUnit.heading_toward(dir)
	var side_yaw := along + PI * 0.5
	if absf(angle_difference(current_yaw, along - PI * 0.5)) < absf(angle_difference(current_yaw, side_yaw)):
		side_yaw = along - PI * 0.5
	var t := smoothstep(FOLLOW_NEAR, FOLLOW_FAR, d)
	var near_zoom := clampf(d * 0.95 + 50.0, FOLLOW_MIN_ZOOM, FOLLOW_MAX_ZOOM)
	var far_offset := deg_to_rad(25.0) * signf(angle_difference(along, side_yaw))
	return {
		"centre": a.lerp(b, 0.5).lerp(a + dir * 12.0, t),
		"zoom": lerpf(near_zoom, 80.0, t),
		"yaw": lerp_angle(side_yaw, along + far_offset, t),
	}


func _on_finished(result: Dictionary) -> void:
	result_panel.show_result(result, player_side, both_auto)


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	if k.keycode == KEY_ESCAPE:
		if lan != null:
			lan.leave()
		get_tree().quit()
	elif k.keycode == KEY_ENTER and runner != null and runner.is_finished():
		if lan != null:
			lan.leave()
			get_tree().change_scene_to_file("res://scenes/main_menu.tscn")
		else:
			get_tree().reload_current_scene()
