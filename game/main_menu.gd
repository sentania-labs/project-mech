class_name MainMenu
extends Control
## scenes/main_menu.tscn: the start screen. The three play buttons replace
## this scene with scenes/battle.tscn, started with the matching options;
## LAN game opens scenes/lan_lobby.tscn.

const BATTLE_SCENE := "res://scenes/battle.tscn"
const LAN_LOBBY_SCENE := "res://scenes/lan_lobby.tscn"

var _buttons: Array[Button] = []
var _sound_panel: AcceptDialog


func _ready() -> void:
	GameAudio.music.set_state("menu")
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
	_add_button(box, "LAN game", func() -> void: get_tree().change_scene_to_file(LAN_LOBBY_SCENE))
	_add_button(box, "Sound", _show_sound)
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


func _show_sound() -> void:
	if _sound_panel == null:
		_sound_panel = preload("res://audio/sound_panel.gd").new()
		add_child(_sound_panel)
	_sound_panel.popup_centered()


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
