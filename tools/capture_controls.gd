extends SceneTree
## Controls-brief evidence: loads the battle scene, drives the camera zoom
## and the pause state through the same paths the player uses (no limit
## overrides: what the player can reach), and saves a still per state.
## Args after `--`: <out-dir> [1280x720|1920x1080].
##
## States captured: default spawn zoom, close zoom (the real min_zoom via
## wheel events), far view (the real max_zoom via wheel events), paused
## (PAUSED overlay + speed label), the F1 help panel, and resumed speed x2.

const BATTLE_SCENE := "res://scenes/battle.tscn"


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var out_dir: String = a[0] if a.size() > 0 else "/tmp/opencode"
	var size_str: String = a[1] if a.size() > 1 else "1280x720"
	_run.call_deferred(out_dir, size_str)


func _run(out_dir: String = "", size_str: String = "1280x720") -> void:
	var parts := size_str.split("x")
	var vp := Vector2i(int(parts[0]), int(parts[1]))
	root.size = vp
	var packed: PackedScene = load(BATTLE_SCENE)
	var scene: Node = packed.instantiate()
	root.add_child(scene)
	for i in 30:
		await process_frame
	var rig: CameraRig = scene.command_screen.camera_rig
	await _still(scene, out_dir + "/default.png")

	# Close: centre on one of our mechs, then wheel in (the real input path)
	# to the player's closest zoom, keeping the anchor on the squad.
	var lead_id: int = scene.view.get_squad_ids()[0]
	var lead_pos: Vector3 = scene.view.get_unit_position(lead_id)
	rig.set_focus(Vector2(lead_pos.x, lead_pos.z))
	var centre := Vector2(vp.x * 0.5, vp.y * 0.45)
	for i in 60:
		await process_frame
		rig.handle_input(_wheel(centre, true))
		# The anchor sits where the cursor is; keep the squad under it by
		# re-centring the focus each tick (the bar covers the bottom third).
		rig.set_focus(Vector2(lead_pos.x, lead_pos.z))
		await process_frame
	await _still(scene, out_dir + "/close.png")

	# Far: wheel out (the real input path) to the player's farthest zoom,
	# at the battle's spawn pitch like the default view.
	rig.set_focus(Vector2(lead_pos.x, lead_pos.z))
	rig.set_pitch_deg(scene.SPAWN_PITCH)
	for i in 80:
		await process_frame
		rig.handle_input(_wheel(centre, false))
		rig.set_pitch_deg(scene.SPAWN_PITCH)
		rig.set_focus(Vector2(lead_pos.x, lead_pos.z))
		await process_frame
	await _still(scene, out_dir + "/far.png")

	# Paused: back to the spawn view, then Space.
	rig.set_zoom_distance(80.0)
	rig.set_pitch_deg(scene.SPAWN_PITCH)
	rig.set_focus(Vector2(lead_pos.x, lead_pos.z))
	await process_frame
	scene.handle_key(KEY_SPACE)
	await process_frame
	await _still(scene, out_dir + "/paused.png")

	# Help: F1 lists every control; capture it over the paused view, then
	# speed x2 on resume so the SPEED label is shown too.
	scene.handle_key(KEY_F1)
	await process_frame
	await _still(scene, out_dir + "/help.png")
	scene.handle_key(KEY_F1)
	scene.handle_key(KEY_SPACE)
	scene.handle_key(KEY_3, true)
	await process_frame
	await _still(scene, out_dir + "/speed_x2.png")

	scene.free()
	quit(0)


static func _wheel(pos: Vector2, up: bool) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.position = pos
	ev.global_position = pos
	ev.button_index = MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
	ev.pressed = true
	return ev


func _still(scene: Node, path: String) -> void:
	for i in 5:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var err := img.save_png(path)
	print("saved %s %dx%d err=%d" % [path, img.get_width(), img.get_height(), err])