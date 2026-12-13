class_name MainMenu
extends Control
## scenes/main_menu.tscn: the start screen. Four buttons; the three play
## buttons replace this scene with scenes/battle.tscn, started with the
## matching options.

const BATTLE_SCENE := "res://scenes/battle.tscn"

var _buttons: Array[Button] = []


func _ready() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.09, 0.10, 0.12)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(360, 0)
	box.add_theme_constant_override("separation", 12)
	center.add_child(box)

	var title := Label.new()
	title.text = "project-mech"
	title.add_theme_font_size_override("font_size", 40)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 16)
	box.add_child(gap)

	_add_button(box, "Play as side one", start_battle.bind(1, false))
	_add_button(box, "Play as side two", start_battle.bind(2, false))
	_add_button(box, "Watch automatic battle", start_battle.bind(1, true))
	_add_button(box, "Quit", func() -> void: get_tree().quit())
	_buttons[0].grab_focus()


func _add_button(parent: Control, text: String, action: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 48)
	b.add_theme_font_size_override("font_size", 20)
	b.pressed.connect(action)
	parent.add_child(b)
	_buttons.append(b)


## Swap this scene for a fresh battle with the given options. The battle scene
## is built unstarted so the options can be set before it runs.
func start_battle(side: int, auto: bool) -> void:
	var battle: Node = (load(BATTLE_SCENE) as PackedScene).instantiate()
	battle.autostart = false
	battle.player_side = side
	battle.both_auto = auto
	var tree := get_tree()
	var root := tree.root
	tree.current_scene = null
	root.add_child(battle)
	tree.current_scene = battle
	battle.start()
	queue_free()
