extends SceneTree
## Controls-brief evidence: loads the battle scene, drives the camera zoom and
## the pause state through the same paths the player uses, and saves a still
## per state. Args after `--`: <out-dir>.
##
## States captured: default spawn zoom, close zoom (min_zoom), far view
## (follow-camera distance), paused (PAUSED overlay + speed label), and the
## F1 help panel.

const BATTLE_SCENE := "res://scenes/battle.tscn"


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var out_dir: String = a[0] if a.size() > 0 else "/tmp/opencode"
	_run.call_deferred(out_dir)


func _run(out_dir: String = "") -> void:
	if out_dir == "":
		var a := OS.get_cmdline_user_args()
		out_dir = a[0] if a.size() > 0 else "/tmp/opencode"
	var packed: PackedScene = load(BATTLE_SCENE)
	var scene: Node = packed.instantiate()
	root.add_child(scene)
	for i in 30:
		await process_frame
	var rig: CameraRig = scene.command_screen.camera_rig
	await _still(scene, out_dir + "/default.png")

	# Close: centre on one of our mechs, then zoom all the way in with the
	# cursor (and the anchor it keeps) at the screen centre.
	var lead_id: int = scene.view.get_squad_ids()[0]
	var lead_pos: Vector3 = scene.view.get_unit_position(lead_id)
	rig.set_focus(Vector2(lead_pos.x, lead_pos.z))
	for i in 60:
		await process_frame
		rig.zoom_around_cursor(0.9, Vector2(640.0, 360.0))
		# The camera keeps the anchor (the squad) under the cursor, which the
		# command bar covers; nudge the focus back to the squad each tick.
		rig.set_focus(Vector2(lead_pos.x, lead_pos.z))
		await process_frame
	await _still(scene, out_dir + "/close.png")

	# Far: the follow-camera distance, like auto mode reaches.
	rig.max_zoom = scene.FOLLOW_MAX_ZOOM
	rig.set_zoom_distance(460.0)
	rig.set_pitch_deg(rig.max_pitch_deg)
	await process_frame
	rig.set_zoom_distance(460.0)
	await process_frame
	await _still(scene, out_dir + "/far.png")

	# Paused: back to the spawn view, then Space.
	rig.set_zoom_distance(80.0)
	rig.set_pitch_deg(scene.SPAWN_PITCH)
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


func _still(scene: Node, path: String) -> void:
	for i in 5:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var err := img.save_png(path)
	print("saved %s err=%d" % [path, err])