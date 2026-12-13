extends SceneTree
## Headless test runner. Finds tests/**/test_*.gd, runs every test_* method
## on a fresh instance, prints a line each and a summary, exits nonzero on failure.
## A test script extends RefCounted (or anything instantiable) and may use
## `assert_true`-style helpers by calling `fail("msg")` via the TestCase base,
## see tests/test_case.gd.
##
## Usage: godot --headless --path . --script tests/runner.gd [-- <name-filter>]

func _init() -> void:
	var filter := ""
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		filter = args[0]
	var files: Array[String] = []
	_find("res://tests", files)
	files.sort()
	var passed := 0
	var failed := 0
	for path in files:
		if filter != "" and filter not in path:
			continue
		var script = load(path)
		if script == null or not script.can_instantiate():
			print("FAIL  %s  (cannot load script)" % path)
			failed += 1
			continue
		var probe = script.new()
		var methods: Array[String] = []
		for m in probe.get_method_list():
			if m.name.begins_with("test_"):
				methods.append(m.name)
		methods.sort()
		for m in methods:
			var t = script.new()
			t.failures = [] if "failures" in t else null
			t.call(m)
			var errs: Array = t.failures if t.failures != null else []
			if errs.is_empty():
				passed += 1
				print("PASS  %s::%s" % [path.trim_prefix("res://"), m])
			else:
				failed += 1
				print("FAIL  %s::%s" % [path.trim_prefix("res://"), m])
				for e in errs:
					print("      " + str(e))
	print("\n%d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 or passed == 0 else 0)

func _find(dir_path: String, out: Array[String]) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for sub in dir.get_directories():
		_find(dir_path.path_join(sub), out)
	for f in dir.get_files():
		if f.begins_with("test_") and f.ends_with(".gd"):
			out.append(dir_path.path_join(f))
