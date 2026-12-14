extends TestCase
## Proof that tests/runner.gd isolates tests: the runner records the root's
## children, the current scene, pause, time scale, window size and content
## scale before each test, and restores them (plus Input) afterwards. The
## first test deliberately leaves the tree and the Input singleton dirty;
## the second (sorting after it) asserts every trace was cleaned up.

const LEFTOVER_NAME := "TestRunnerLeftover"


## Runs first (alphabetical): leaves a node on the root, makes the tree
## paused, changes the time scale, and parks a key press the test never
## releases (the classic leak: Input.is_key_pressed stays true for the rest
## of the process).
func test_a_leaves_everything_dirty() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var leftover := Node.new()
	leftover.name = LEFTOVER_NAME
	tree.root.add_child(leftover)
	tree.paused = true
	Engine.time_scale = 4.0
	var a := InputEventKey.new()
	a.keycode = KEY_W
	a.pressed = true
	Input.parse_input_event(a)
	# No release, no free, no restore: on purpose.


## Runs second: everything the first test left must be gone.
func test_b_finds_the_state_clean() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var leftover: Node = tree.root.find_child(LEFTOVER_NAME, true, false)
	check(leftover == null, "the leftover node is gone from the root")
	check(not tree.paused, "the tree is unpaused")
	check_eq(Engine.time_scale, 1.0, "the time scale is back to 1")
	check(not Input.is_key_pressed(KEY_W), "no key is left held down")