extends CommandScreen
## Audio feedback on the existing command input paths.

func _ready() -> void:
	super._ready()
	selection_changed.connect(_on_selection)


func _on_selection(ids: Array) -> void:
	if command_sink != null and not ids.is_empty():
		GameAudio.play_interface("ui_select")


func _handle_right_click(screen_pos: Vector2) -> bool:
	var accepted := super._handle_right_click(screen_pos)
	if command_sink != null:
		_play_order(accepted)
	return accepted


func handle_input(event: InputEvent) -> bool:
	var handled := super.handle_input(event)
	if command_sink != null and event is InputEventKey and event.pressed and not event.echo:
		var code: Key = event.keycode if event.keycode != KEY_NONE else event.physical_keycode
		# The base input handler skips issue_stop_order when there is no selection.
		if code == KEY_X and get_selected_ids().is_empty():
			_play_order(false)
	return handled


func issue_stop_order() -> void:
	_prune_invalid_selection()
	super.issue_stop_order()
	if command_sink != null:
		_play_order(not get_selected_ids().is_empty())


func _play_order(accepted: bool) -> void:
	GameAudio.play_interface("ui_order_given" if accepted else "ui_order_refused")
