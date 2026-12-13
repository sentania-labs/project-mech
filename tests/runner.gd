extends SceneTree
## Headless test runner. Finds tests/**/test_*.gd, runs every test_* method
## on a fresh instance (awaiting it, so async tests work), prints a line each
## and a summary, exits nonzero on failure.
## A test script may extend TestCase (check helpers) or any plain RefCounted;
## a plain test fails only on an engine error or failed assert().
## Any engine error or assert() failure during a test marks it FAIL.
## A test that does not finish in TIMEOUT_SEC fails.
##
## Usage: godot --headless --path . --script tests/runner.gd [-- <path-filter>]

const TIMEOUT_SEC := 10.0

class ErrorLogger extends Logger:
	var errors: Array[String] = []
	func _log_error(function: String, file: String, line: int, code: String, rationale: String, editor_notify: bool, error_type: int, script_backtraces: Array) -> void:
		errors.append("%s:%d %s %s" % [file, line, code, rationale])

var _logger := ErrorLogger.new()
var _done := false

func _init() -> void:
	OS.add_logger(_logger)
	_run_all.call_deferred()

func _run_all() -> void:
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
			var name := "%s::%s" % [path.trim_prefix("res://"), m]
			_logger.errors.clear()
			_done = false
			_invoke(t, m)
			var start := Time.get_ticks_msec()
			while not _done and (Time.get_ticks_msec() - start) < TIMEOUT_SEC * 1000.0:
				await process_frame
			var errs: Array = []
			if not _done:
				errs.append("timed out after %ds (awaited signal never fired?)" % int(TIMEOUT_SEC))
			if "failures" in t:
				errs.append_array(t.failures)
			errs.append_array(_logger.errors)
			if errs.is_empty():
				passed += 1
				print("PASS  " + name)
			else:
				failed += 1
				print("FAIL  " + name)
				for e in errs:
					print("      " + str(e))
	print("\n%d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 or passed == 0 else 0)

func _invoke(t, m: String) -> void:
	await t.call(m)
	_done = true

func _find(dir_path: String, out: Array[String]) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for sub in dir.get_directories():
		_find(dir_path.path_join(sub), out)
	for f in dir.get_files():
		if f.begins_with("test_") and f.ends_with(".gd"):
			out.append(dir_path.path_join(f))
