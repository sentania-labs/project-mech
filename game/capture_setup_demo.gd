extends Control
## Temporary capture helper: shows the setup or the summary scene for the
## screenshot tool. SELECTED by env var SETUP_SCREEN=setup|summary.

const SETUP_SCENE := "res://scenes/battle_setup.tscn"
const SUMMARY_SCENE := "res://scenes/battle_summary.tscn"


func _ready() -> void:
	var which := OS.get_environment("SETUP_SCREEN")
	if which == "summary":
		var runner := BattleRunner.new()
		runner.setup(11, [1, 2], TerrainGround.new())
		runner.running = false
		runner.advance(BattleRunner.MAX_SECONDS)
		var host: Control = (load(SUMMARY_SCENE) as PackedScene).instantiate()
		host.result = runner.result
		add_child(host)
		runner.free()
	else:
		var setup: Control = (load(SETUP_SCENE) as PackedScene).instantiate()
		setup.player_side = 1
		add_child(setup)
