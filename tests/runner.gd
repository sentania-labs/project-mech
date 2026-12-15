extends SceneTree
## Headless test runner. Finds tests/**/test_*.gd, runs every test_* method
## on a fresh instance (awaiting it, so async tests work), prints a line each
## and a summary, exits nonzero on failure.
## A test script may extend TestCase (check helpers) or any plain RefCounted;
## a plain test fails only on an engine error or failed assert().
## Any engine error or assert() failure during a test marks it FAIL.
## A test that does not finish in TIMEOUT_SEC fails. A test script that
## legitimately does a lot of real work (several scene builds and whole
## battles) may declare `var timeout_sec := 90.0` to get a longer limit.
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
			var before_children := root.get_children()
			var before_scene: Node = current_scene
			var before_paused := paused
			var before_time_scale := Engine.time_scale
			var before_size := root.get_window().size if root.get_window() != null else Vector2i.ZERO
			var before_scale := root.get_window().content_scale_factor if root.get_window() != null else 1.0
			var limit := TIMEOUT_SEC
			if "timeout_sec" in t:
				limit = maxf(TIMEOUT_SEC, float(t.timeout_sec))
			_invoke(t, m)
			var start := Time.get_ticks_msec()
			while not _done and (Time.get_ticks_msec() - start) < limit * 1000.0:
				await process_frame
			var errs: Array = []
			if not _done:
				errs.append("timed out after %ds (awaited signal never fired?)" % int(limit))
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
			await _reset_after_test(before_children, before_scene, before_paused, before_time_scale, before_size, before_scale)
	print("\n%d passed, %d failed" % [passed, failed])
	quit(1 if failed > 0 or passed == 0 else 0)

func _invoke(t, m: String) -> void:
	await t.call(m)
	_done = true


## After each test: free nodes the test added to the root, restore the scene,
## pause, time scale and window size, and reset Input. Then wait two frames so
## the frees and input take effect before the next test starts.
func _reset_after_test(
	before_children: Array[Node],
	before_scene: Node,
	before_paused: bool,
	before_time_scale: float,
	before_size: Vector2i,
	before_scale: float
) -> void:
	# Free any new root children the test left behind.
	for c in root.get_children():
		if c not in before_children and is_instance_valid(c):
			root.remove_child(c)
			c.free()
	# Restore current_scene.
	current_scene = before_scene
	# Restore paused and time scale.
	paused = before_paused
	Engine.time_scale = before_time_scale
	# Restore window size and content scale.
	var win := root.get_window()
	if win != null:
		win.size = before_size
		win.content_scale_factor = before_scale
	# Reset Input: flush buffered events, release all held actions, and send
	# one mouse motion to the centre so no stale pointer sits at a screen edge.
	Input.flush_buffered_events()
	for action in InputMap.get_actions():
		Input.action_release(action)
	# Release the keys the camera tests use: the runner cannot enumerate raw
	# key state, but a test that pressed one and never released it would
	# leave the key held for the rest of the process (panning every later
	# rig). Send a release for the common movement and speed keys.
	for code in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_Q, KEY_E,
			KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT,
			KEY_X, KEY_SPACE, KEY_KP_ADD, KEY_KP_SUBTRACT]:
		var rel := InputEventKey.new()
		rel.keycode = code
		rel.pressed = false
		Input.parse_input_event(rel)
	var centre := Vector2(root.get_visible_rect().size.x * 0.5, root.get_visible_rect().size.y * 0.5)
	var ev := InputEventMouseMotion.new()
	ev.position = centre
	ev.global_position = centre
	Input.parse_input_event(ev)
	# Two frames for the frees and input to take effect.
	await process_frame
	await process_frame

func _find(dir_path: String, out: Array[String]) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for sub in dir.get_directories():
		_find(dir_path.path_join(sub), out)
	for f in dir.get_files():
		if f.begins_with("test_") and f.ends_with(".gd"):
			out.append(dir_path.path_join(f))
