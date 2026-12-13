extends SceneTree
## Loads a scene, waits N frames, saves the viewport to a PNG, quits.
## Args after `--`: <scene> <out.png> <frames>

func _init() -> void:
	var a := OS.get_cmdline_user_args()
	var scene_path: String = a[0]
	var out: String = a[1]
	var frames := int(a[2]) if a.size() > 2 else 10
	var packed: PackedScene = load(scene_path)
	if packed == null:
		push_error("cannot load " + scene_path)
		quit(2)
		return
	root.add_child(packed.instantiate())
	for i in frames:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var err := img.save_png(out)
	print("saved %s %dx%d err=%d" % [out, img.get_width(), img.get_height(), err])
	quit(0 if err == OK else 3)
