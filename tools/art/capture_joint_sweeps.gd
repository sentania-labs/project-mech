extends SceneTree
## Render the review views and one joint at a time at both 45-degree limits.
## User arguments are the review scene and output folder. An optional third
## argument limits the sweep to one joint.

const Review = preload("res://tools/art/mech_review.gd")


func _initialize() -> void:
	_capture.call_deferred()


func _capture() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		printerr("Supply the review scene and an absolute output folder.")
		quit(2)
		return
	var scene := load(args[0]) as PackedScene
	if scene == null:
		quit(2)
		return
	var review := scene.instantiate() as Review
	root.add_child(review)
	if DirAccess.make_dir_recursive_absolute(args[1]) != OK:
		quit(2)
		return

	var joints := review.joint_names()
	if args.size() > 2:
		if args[2] not in joints:
			printerr("Unknown joint " + args[2])
			quit(2)
			return
		joints = [args[2]]
	else:
		for view in Review.VIEWS:
			review.show_view(view)
			if not await _save_frame(args[1].path_join(view + ".png")):
				quit(1)
				return
	for joint in joints:
		for angle in [-45.0, 45.0]:
			for rear in [false, true]:
				review.show_joint(joint, angle, rear)
				var side := "rear" if rear else "front"
				var degrees := "+45" if angle > 0 else "-45"
				var filename := "%s_%s_%s.png" % [joint, degrees, side]
				var output := args[1].path_join(filename)
				if not await _save_frame(output):
					quit(1)
					return
		print(joint + " ±45° from front and rear")
	quit()


func _save_frame(output: String) -> bool:
	await process_frame
	await RenderingServer.frame_post_draw
	if root.get_texture().get_image().save_png(output) != OK:
		printerr("Capture failed: " + output)
		return false
	return true
