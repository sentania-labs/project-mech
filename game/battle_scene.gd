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
## Opening view of the player's squad: closer than the old 125 m spawn, so a
## mech fills a good share of the screen height.
const SPAWN_FOCUS_BACK := 25.0
const SPAWN_ZOOM := 80.0
const SPAWN_PITCH := 42.0
## The follow camera blends from "both of the fighting pair, seen side on"
## (closer than FOLLOW_NEAR) to "behind side one's unit, its target ahead"
## (farther than FOLLOW_FAR), so a pair closing in never makes it jump.
const FOLLOW_NEAR := 250.0
const FOLLOW_FAR := 400.0
const FOLLOW_MAX_ZOOM := 700.0
## How fast the follow camera eases toward its aim (per second).
const FOLLOW_EASE := 1.3
## The most zoomed-in the player may get: far enough that a centred mech
## (top at about 16 m for the tallest, a light at 7) stays fully on screen
## at the spawn pitch, with no crop into the model.
const PLAYER_MIN_ZOOM := 30.0
## Battle speeds for Shift+1/2/3 (plain 1-4 select squad slots).
const SPEED_STEPS: Array[float] = [0.5, 1.0, 2.0]

const MAIN_MENU_SCENE := "res://scenes/main_menu.tscn"
const SUMMARY_SCENE := "res://scenes/battle_summary.tscn"

@export var player_side := 1
@export var both_auto := false
@export var seed_value := 7
## The setup this battle was started with (player side and mode), handed to
## the after-battle summary so "play again" keeps the same setup.
var battle_setup: BattleSetup
## True when `battle_setup` is a duplicate the summary allocated and never
## added to the tree: free it directly when this battle goes, unless the
## next summary adopts it (then the summary host owns the free).
var frees_battle_setup := false
## Set when a summary takes over and adopts `battle_setup`: the summary host
## owns it from then on, this battle must not free it (review finding 9).
var _setup_handed_to_summary := false
## Replace the battle scene with the full summary when it ends. Set by the
## scene that started the battle (tests leave it false and read the result).
@export var use_summary := true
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
var _help_visible := false


func _ready() -> void:
	if autostart:
		read_options(OS.get_cmdline_user_args())
		start()


func _exit_tree() -> void:
	# Review finding 9: the summary hands this battle a duplicated setup that
	# never entered the tree; free it here, queue_free would not. When a
	# summary took over and adopted it, the summary host owns the free.
	if frees_battle_setup and not _setup_handed_to_summary \
			and battle_setup != null and is_instance_valid(battle_setup):
		battle_setup.free()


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
	# Double-click on a unit card: centre the camera on that unit.
	command_screen.unit_focus_requested.connect(_on_unit_focus_requested)

	for u in runner.battle.units:
		var d := MechDisplay.new()
		units_root.add_child(d)
		d.setup(u, runner.ground, wreck_root)
		d.update_from(u, runner.display_position(u), runner.display_heading(u), 0.0, runner.display_twist(u))
		displays[u.id] = d
		# Enemies are hidden until the player's side has spotted them, and
		# their display withholds damage while hidden (see _process).
		if u.side != player_side:
			d.visible = false
			d.hidden = true
		view.heights[u.id] = d.height
		view.ring_clearances[u.id] = d.selection_ring_clearance()
		command_screen.register_unit_visual(u.id, d.body)
	effects.displays = displays
	runner.stepped.connect(effects.on_events)
	runner.finished.connect(_on_finished)
	# One battle clock for every display timer: poses, walkers, weapon
	# effects and falling wreckage age by this delta, never frame time, so
	# they freeze while paused and run at speed_scale in step with the sim.
	runner.clock_delta.connect(effects.advance)
	runner.clock_delta.connect(func(delta: float) -> void:
		if delta > 0.0:
			for d: MechDisplay in displays.values():
				d.tick_clock(delta))
	runner.clock_delta.connect(_step_wreckage)

	_setup_camera()
	_build_hud()
	var audio := BattleAudio.new()
	add_child(audio)
	audio.setup(runner, effects, displays, player_side)
	if lan != null:
		lan.attach(self)
		# LAN has its own help rows: P pauses through the session and
		# speed is fixed. Single-player keeps the default rows.
		command_screen.help_panel.set_rows(HelpPanel.HELP_ROWS_LAN)
	command_screen.command_bar.set_speed_text(speed_text())


func speed_text() -> String:
	if lan != null:
		# Speed is the host's and the joiner's alike: the battle clock is the
		# session's, and changing it for one player would desync the views.
		return "SPEED: LAN"
	if runner.paused:
		return "PAUSED (x%.2f)" % runner.speed_scale
	if absf(runner.speed_scale - 1.0) < 1e-6:
		# Nominal speed needs no label; only the pauses and the changes show.
		return ""
	return "SPEED x%.2f" % runner.speed_scale


func _setup_camera() -> void:
	var rig := command_screen.camera_rig
	rig.ground = runner.ground
	rig.bounds_min = Vector2(-480.0, -480.0)
	rig.bounds_max = Vector2(480.0, 480.0)
	# Zoom-out reaches the whole 1000 m map square (most of it above the
	# command bar); zoom-in stops where a centred mech still fits fully on
	# screen. The picking ray limit covers the widest view.
	rig.max_zoom = FOLLOW_MAX_ZOOM
	rig.min_zoom = PLAYER_MIN_ZOOM
	rig.camera.far = 2500.0
	CommandScreen.heightfield_max_ray_dist = 1900.0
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
	_minimap.on_order_target = _on_minimap_order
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
		# Enemies are only drawn once the player's side has spotted them.
		# While an enemy is hidden its display also withholds damage: a
		# detached part or a collapse would show where it is. The moment it
		# is spotted, sync_damage releases everything that happened.
		if u.side != player_side:
			var spotted := runner.battle.is_spotted(player_side, u)
			d.visible = spotted
			d.hidden = not spotted
		# Poses follow the battle state every frame. Their timers (walker,
		# collapse) age only on the battle clock (clock_delta -> tick_clock),
		# so they freeze while paused and run at speed_scale with the sim.
		d.update_from(u, runner.display_position(u), runner.display_heading(u), 0.0, runner.display_twist(u))
	# The follow camera is UI, not simulation: it eases on real time so it
	# keeps panning smoothly while the battle is paused.
	if both_auto and not runner.is_finished():
		_follow_action(delta)
	_update_status()


## Fallen wreckage ages on the battle clock: a paused battle leaves parts
## hanging where the hit threw them.
func _step_wreckage(delta: float) -> void:
	if delta <= 0.0:
		return
	for child in wreck_root.get_children():
		if child is FallingPart:
			child.advance(delta)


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
		if lan != null:
			# Space and P both pause through the session; speed is fixed.
			_status.text += "\nSpace / P: pause (speed fixed in LAN)   F1: all controls   Esc: quit"
		else:
			_status.text += "\nSpace: pause   Shift+1/2/3: speed   F1: all controls   Esc: quit"
	# Status and hint scale with the bar, so they stay readable at 1080p.
	var ui_scale := CommandBar.scale_for_viewport(command_screen._get_viewport_size())
	_status.add_theme_font_size_override("font_size", maxi(15, roundi(15.0 * ui_scale)))
	_update_help_position()


## Keep the F1 help panel just below the status label, fully on screen and
## clear of the command bar: never pushed down by its own height, and
## clamped so its bottom stays above the bar.
func _update_help_position() -> void:
	if command_screen == null or command_screen.help_panel == null or _status == null:
		return
	var status_h := _status.size.y
	if status_h < 10.0:
		status_h = 56.0
	var top := _status.position.y + status_h + 12.0
	if _help_visible:
		var vp_sz := command_screen._get_viewport_size()
		var bar_top := vp_sz.y - command_screen.command_bar.get_current_bar_height(vp_sz)
		# Fully on screen and clear of the command bar.
		top = minf(top, bar_top - command_screen.help_panel.size.y - 8.0)
		top = maxf(top, 0.0)
	command_screen.help_panel.position = Vector2(_status.position.x, top)


## The player's clock and help controls, on the same input path the UI tests
## use: CommandScreen.handle_input returns false for keys it does not claim
## (Space, F1), and Shift+1/2/3 for the speeds because plain 1-3 select squad
## slots there. Returns true when the key was consumed.
func handle_key(code: Key, shift := false) -> bool:
	if runner == null or runner.battle == null:
		return false
	match code:
		KEY_SPACE:
			# In a LAN game the pause belongs to the session (both players see
			# it) and P is the way in; Space does exactly what P does. The
			# joiner never runs the battle, so `runner.paused` stays untouched.
			if lan != null:
				lan.toggle_pause()
				return true
			set_paused(not runner.paused)
			return true
		KEY_1, KEY_2, KEY_3:
			if shift and not both_auto:
				if lan != null:
					# Refused with a reason in the speed label.
					command_screen.command_bar.set_speed_text(speed_text())
					return true
				set_speed(SPEED_STEPS[int(code) - int(KEY_1)])
				return true
			return false
		KEY_F1:
			command_screen.help_panel.toggle()
			_help_visible = command_screen.help_panel.visible
			_update_help_position()
			return true
	return false


## Right-click on the minimap: move the selected units to that point. The
## feedback matches what the sink does: while the session gate refuses orders
## (LAN pause, countdown, over) nothing changes and the bar says so, and the
## text reports the point the battle actually took (the sink clamps to the
## battlefield, which is narrower than the map the minimap draws).
func _on_minimap_order(world: Vector2) -> void:
	var selected := command_screen.get_selected_ids()
	if selected.is_empty() or sink == null:
		return
	if not _orders_will_land():
		command_screen.command_bar.set_last_order_text("ORDER REFUSED: battle is not running")
		return
	sink.move(selected, Vector3(world.x, float(runner.ground.height_at(world.x, world.y)), world.y),
		command_screen.pace)
	command_screen.order_given()
	var u: SimUnit = runner.battle.get_unit(int(selected[0]))
	if u != null and u.move_order == SimUnit.Move.GOTO:
		command_screen.command_bar.set_last_order_text("ORDER: MOVE (%.0f, %.0f)" % [u.move_point.x, u.move_point.y])


## True when an order given now reaches the battle (the host's LAN sink is
## gated on the session being open; outside LAN there is no gate).
func _orders_will_land() -> bool:
	if lan is LanHost:
		return (lan as LanHost).orders_open()
	return true


## Double-click on a unit card: centre the camera on the unit.
func _on_unit_focus_requested(unit_id) -> void:
	command_screen.focus_unit(unit_id)


func set_paused(paused: bool) -> void:
	if runner == null:
		return
	runner.paused = paused
	command_screen.pause_overlay.set_paused(paused and not runner.is_finished())
	command_screen.command_bar.set_speed_text(speed_text())


func set_speed(value: float) -> void:
	if runner == null or value <= 0.0:
		return
	runner.speed_scale = value
	command_screen.command_bar.set_speed_text(speed_text())


## Camera for auto mode: frame the closest pair of enemies (where the fight
## is), eased so switching pairs pans smoothly. While they are still far
## apart, stay with side one's unit of that pair, looking toward the enemy.
## Only spotted enemies count: the camera never reveals a mech no one has
## seen. With nothing spotted it stays where it is.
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
			if not runner.battle.is_spotted(1, e):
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
	if use_summary:
		# The full summary scene takes over; the small panel never shows.
		_show_summary.call_deferred(result)
	else:
		result_panel.show_result(result, player_side, both_auto)


## The after-battle summary: its own scene, over this one, carrying the
## result and the setup. Outside a LAN game this scene frees itself when the
## summary takes over. In a LAN game the connection lives in this scene (the
## lobby hands it over as a child), so the scene stays in the tree and hides
## itself under the summary; "Back to start" frees the pair together.
func _show_summary(result: Dictionary) -> void:
	var summary: Control = (load(SUMMARY_SCENE) as PackedScene).instantiate()
	summary.result = result
	summary.setup = battle_setup
	if summary.setup != null:
		# A duplicate the summary allocated for this battle: from now on the
		# summary host owns it (it may duplicate it again for the next battle
		# and free it), this battle must not.
		_setup_handed_to_summary = true
		# The duplicate never entered the tree, so the summary host frees it
		# directly when it goes.
		summary.frees_setup = frees_battle_setup
	if summary.setup == null:
		summary.setup = BattleSetup.new()
		summary.setup.player_side = player_side
		summary.setup.both_auto = both_auto
		summary.setup.seed_value = seed_value
		# Review finding 9: nothing adds this stand-in to the tree, so the
		# summary frees it directly when it goes (queue_free would not).
		summary.frees_setup = true
	summary.battle_scene = scene_file_path
	summary.lan = lan
	# The joiner's replica never steps, so it has no per-unit numbers: the
	# summary shows the winner and battle length only, with one button.
	# (Its setup is the stand-in's, player_side 1: no verdict for it.)
	summary.joiner = lan != null and runner is ReplicaRunner
	var tree := get_tree()
	tree.root.add_child(summary)
	tree.current_scene = summary
	if lan == null:
		queue_free()
	else:
		# Stay in the tree, hidden under the summary: it owns the
		# connection. "Back to start" frees it together with the summary.
		summary.battle = self
		set_process(false)


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	if k.keycode == KEY_ESCAPE:
		# Once the battle is over the summary scene handles the keys (and
		# leaves the LAN game before going back). Before that, Esc quits,
		# saying goodbye in a LAN game first.
		if use_summary and runner != null and runner.is_finished():
			return
		if lan != null:
			lan.leave()
		get_tree().quit()
	elif k.keycode == KEY_ENTER and runner != null and runner.is_finished():
		if use_summary:
			# The summary scene's buttons take over from here.
			return
		if lan != null:
			lan.leave()
			get_tree().change_scene_to_file(MAIN_MENU_SCENE)
		else:
			get_tree().reload_current_scene()
		return
	var code := k.keycode if k.keycode != KEY_NONE else k.physical_keycode
	if handle_key(code, k.shift_pressed):
		get_viewport().set_input_as_handled()
