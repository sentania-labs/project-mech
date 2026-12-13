extends SceneTree

const DataLoader = preload("res://data/loader.gd")


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 1:
		printerr("Usage: tools/check_data.sh [data_directory]")
		quit(2)
		return
	var result := DataLoader.load_all("res://data" if args.is_empty() else args[0])
	if not result.errors.is_empty():
		for message in result.errors:
			printerr(message)
		quit(1)
		return
	print("Validated %d units and %d weapons." % [result.units.size(), result.weapons.size()])
	quit()
