extends Control
## scenes/battle_summary.tscn: the after-battle summary scene. It hosts the
## summary screen; the buttons swap the scene for the next one: a fresh battle
## (play again, same battle again) or the start screen (back to start). In a
## LAN game the summary offers only "Back to start", which leaves the game
## (lan.leave()) before the start screen appears.

const SUMMARY_SCENE := "res://scenes/battle_summary_screen.tscn"
const MAIN_MENU_SCENE := "res://scenes/main_menu.tscn"

## What the finished battle leaves for the summary.
var result: Dictionary = {}
## The setup the battle was run with (side, mode, seed); only the side, mode
## and seed are read by the buttons. Null in a LAN joiner, whose battle the
## lobby started.
var setup: BattleSetup
## The battle scene "play again" and "same battle again" start.
var battle_scene := "res://scenes/battle.tscn"
## The LAN peer of this battle, if any. Set before this scene enters the
## tree. "Back to start" says goodbye first.
var lan: LanPeer = null
## True for the joiner's view: its replica never steps, so it has no stats;
## the screen shows winner and battle length only, with one button.
var joiner := false
## The LAN battle scene this summary was raised from. In a LAN game the
## battle scene stays in the tree (it owns the connection), hidden under
## this summary; "Back to start" frees it together with the summary.
var battle: Node = null
## True when `setup` is a stand-in the battle scene allocated but never
## added to the tree (review finding 9): free it directly when this host
## goes, it cannot leak through the tree.
var frees_setup := false


func _exit_tree() -> void:
	if frees_setup and setup != null and is_instance_valid(setup):
		setup.free()


func _ready() -> void:
	var summary: Control = (load(SUMMARY_SCENE) as PackedScene).instantiate()
	summary.result = result
	summary.setup = setup
	summary.joiner = joiner
	if joiner:
		# The joiner's battle came from the lobby, not a setup screen; the
		# summary must not render a "you commanded" verdict for it.
		summary.setup = null
	summary.play_again.connect(func() -> void: _start_battle(_new_seed()))
	summary.same_battle.connect(func() -> void: _start_battle(setup.seed_value if setup != null else 7))
	summary.back_to_start.connect(_back_to_start)
	add_child(summary)


func _start_battle(seed_value: int) -> void:
	# Review finding 2: a replay from a LAN summary must leave the game
	# first, or the old connection outlives the swap.
	if lan != null:
		lan.leave()
	var tree := get_tree()
	var next: Node = (load(battle_scene) as PackedScene).instantiate()
	next.autostart = false
	next.player_side = setup.player_side if setup != null else 1
	next.both_auto = setup.both_auto if setup != null else true
	next.seed_value = seed_value
	# Review finding 4: the battle this summary was raised from keeps its own
	# setup; a shared BattleSetup would have carried the drawn seed back into
	# the next summary, so "Same battle again" replayed the last draw instead
	# of the seed the player chose.
	if setup != null and is_instance_valid(setup):
		var fresh: BattleSetup = setup.duplicate()
		fresh.seed_value = seed_value
		# The duplicate never enters the tree (the battle scene owns it from
		# here), so the next battle frees it when it goes: queue_free on an
		# unattached node would silently leak it.
		next.frees_battle_setup = true
		next.battle_setup = fresh
	else:
		next.battle_setup = null
	tree.current_scene = null
	tree.root.add_child(next)
	tree.current_scene = next
	if battle != null and is_instance_valid(battle):
		battle.get_parent().remove_child(battle)
		battle.free()
	next.call("start")
	queue_free()


## A seed for the next battle: a fresh random draw. Review finding 4: the
## old guard returned the previous seed when the draw happened to equal it,
## so "Play again" could replay the battle it had just replaced.
func _new_seed() -> int:
	return randi() % 1000000 + 1


func _back_to_start() -> void:
	if lan != null:
		lan.leave()
	if battle != null and is_instance_valid(battle):
		battle.get_parent().remove_child(battle)
		battle.free()
	var tree := get_tree()
	var menu: Control = (load(MAIN_MENU_SCENE) as PackedScene).instantiate()
	tree.root.add_child(menu)
	tree.current_scene = menu
	queue_free()