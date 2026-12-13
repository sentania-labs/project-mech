class_name MainMenu
extends Control
## scenes/main_menu.tscn: the start screen. The three play buttons open the
## battle setup screen (scenes/battle_setup.tscn), which swaps itself for
## scenes/battle.tscn once confirmed; LAN game opens scenes/lan_lobby.tscn.

const BATTLE_SCENE := "res://scenes/battle.tscn"
const SETUP_SCENE := "res://scenes/battle_setup.tscn"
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

	_add_button(box, "Play as side one", open_setup.bind(1))
	_add_button(box, "Play as side two", open_setup.bind(2))
	_add_button(box, "Watch automatic battle", open_auto_setup)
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


## Open the setup screen for the given side (the "Play as" buttons), or with
## both sides on auto (the "Watch automatic battle" button).
func open_setup(side: int) -> void:
	_open_setup(side, false)


func open_auto_setup() -> void:
	_open_setup(1, true)


func _open_setup(side: int, auto: bool) -> void:
	var setup: Control = (load(SETUP_SCENE) as PackedScene).instantiate()
	setup.player_side = side
	setup.both_auto = auto
	# The menu stays in the tree until the battle exists, so its handlers
	# can reach it when the deferred signals fire.
	setup.setup_confirmed.connect(_on_setup_confirmed.bind(setup, auto))
	setup.setup_cancelled.connect(_on_setup_cancelled.bind(setup))
	_swap_scene(setup)


func _on_setup_confirmed(setup: Control, auto: bool) -> void:
	start_battle(setup.player_side, auto, setup.seed_value)
	setup.queue_free()


func _on_setup_cancelled(setup: Control) -> void:
	# Review finding 6: going back must restore this menu as the current
	# scene (and keyboard focus), not just free the setup and leave
	# current_scene null with a stale menu under the next screen.
	setup.queue_free()
	if get_parent() == get_tree().root:
		get_tree().current_scene = self
	_buttons[0].grab_focus()


## Swap this scene for a fresh battle with the given options. The battle
## scene is built unstarted so the options can be set before it runs. Called
## by the setup screen's confirm handler while both screens are still in the
## tree; they free themselves afterwards.
func start_battle(side: int, auto: bool, seed_value: int = 7) -> void:
	var battle: Node = (load(BATTLE_SCENE) as PackedScene).instantiate()
	battle.autostart = false
	battle.player_side = side
	battle.both_auto = auto
	battle.seed_value = seed_value
	_swap_scene(battle)
	battle.call("start")
	queue_free()


## Make `node` the current scene in place of this one. Both stay in the tree
## until the caller frees them.
func _swap_scene(node: Node) -> void:
	var tree := get_tree()
	tree.current_scene = null
	tree.root.add_child(node)
	tree.current_scene = node
