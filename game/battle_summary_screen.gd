## The after-battle summary scene: its own screen over nothing (the battle
## scene has already gone), with the winner, the battle length and every
## mech's record, and the three buttons. Reached through scenes/
## battle_summary.tscn, which hosts this screen and swaps the scenes.
class_name BattleSummaryScreen
extends Control
## The after-battle summary, shown when the battle ends in its own scene
## (scenes/battle_summary.tscn), replacing the old small result panel. Shows
## the winner, the battle length and every mech on both sides: damage dealt,
## damage taken, locations lost, kills, and whether it survived. Buttons:
## play again (same setup, new seed), same battle again (same seed), back to
## start. Keyboard: Tab moves, Enter chooses, Esc goes back to start.

signal play_again()      # same side and mode, a new seed
signal same_battle()     # identical setup, identical seed
signal back_to_start()

var setup: BattleSetup
var result: Dictionary = {}
## True in a LAN joiner's battle: its ReplicaRunner never steps, so it has
## no per-unit numbers. The summary then shows the winner and battle length
## only, and offers only "Back to start".
var joiner := false


func _ready() -> void:
	# UX M4: the anchors and offsets must be set together; _ready runs before
	# the node enters the tree, and set_anchors_preset alone left the offsets
	# stale (a 0x0 screen).
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = UiTheme.BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 40)
	margin.add_theme_constant_override("margin_right", 40)
	margin.add_theme_constant_override("margin_top", 30)
	margin.add_theme_constant_override("margin_bottom", 30)
	add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	# UX M4: the column fills the margin so the tables (the expanding region)
	# centre the content instead of leaving a hole between title and buttons.
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(box)

	if joiner:
		# UX M5: no tables to expand, so the column centres itself: equal
		# spacers above and below the content.
		var top_spacer := Control.new()
		top_spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
		box.add_child(top_spacer)
	_build_header(box)
	_build_sides(box)
	if joiner:
		var bottom_spacer := Control.new()
		bottom_spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
		box.add_child(bottom_spacer)
	_build_footer(box)
	_buttons[0].grab_focus()
	# UX L7: the input guard. A held Enter from the fight must not fire the
	# focused button, so presses for 0.4 s after opening do nothing.
	_guard_until_ms = Time.get_ticks_msec() + 400


var _buttons: Array[Button] = []
## Wall-clock ms until which button presses are ignored (UX L7 guard); 0
## means no guard.
var _guard_until_ms := 0


func _build_header(box: VBoxContainer) -> void:
	var winner := int(result.get("winner", 0))
	# Review finding 10 / UX M1: a played battle (a setup naming the
	# commanded side) also gets the player's verdict; an automatic watch
	# keeps the plain winner line.
	var player_side := int(setup.player_side) if setup != null and not setup.both_auto else 0
	var verdict := ""
	if winner != 0 and player_side != 0:
		if winner == player_side:
			verdict = "VICTORY"
		else:
			verdict = "DEFEAT"
	if not verdict.is_empty():
		var v := Label.new()
		v.text = verdict
		v.add_theme_font_size_override("font_size", 34)
		v.add_theme_color_override("font_color", UiTheme.GREEN if verdict == "VICTORY" else UiTheme.RED)
		v.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(v)
	var title := Label.new()
	if winner == 0:
		title.text = "DRAW"
		title.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
	else:
		# Sentence case: the old "SIDE TWO wins" mixed upper and lower case.
		title.text = "%s wins" % ResultPanel.side_name(winner)
		title.add_theme_color_override("font_color", MechDisplay.SIDE_COLOURS[winner])
	title.add_theme_font_size_override("font_size", 34)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)

	var t := float(result.get("time", 0.0))
	var sub := Label.new()
	# UX L8: a proper separator and a capitalised reason, not " -  time limit".
	var reason := str(result.get("reason", ""))
	if not reason.is_empty():
		reason = reason[0].to_upper() + reason.substr(1)
	sub.text = "Battle length %d:%02d  ·  %s" % [int(t) / 60, int(t) % 60, reason]
	sub.add_theme_font_size_override("font_size", 16)
	sub.add_theme_color_override("font_color", UiTheme.TEXT)
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(sub)
	if joiner:
		# The joiner's replica never steps, so it has no per-unit numbers.
		# UX M5: readable, not a dim whisper.
		var note := Label.new()
		note.text = "Per-mech numbers stay with the host in a LAN game."
		note.add_theme_font_size_override("font_size", 16)
		note.add_theme_color_override("font_color", UiTheme.TEXT)
		note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(note)


func _build_sides(box: VBoxContainer) -> void:
	if joiner:
		# No stats to show: the header already says so.
		return
	var stats: Array = result.get("stats", [])
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(row)
	for side in [1, 2]:
		_side_panel(row, side, stats)


## One side's table: a heading over a six-column grid, one row per unit.
func _side_panel(parent: Container, side: int, stats: Array) -> void:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(560, 0)
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	panel.add_theme_stylebox_override("panel", UiTheme.panel_style())
	parent.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.add_theme_constant_override("margin_left", 16)
	box.add_theme_constant_override("margin_right", 16)
	box.add_theme_constant_override("margin_top", 10)
	box.add_theme_constant_override("margin_bottom", 12)
	panel.add_child(box)

	var heading := Label.new()
	heading.text = ResultPanel.side_name(side).to_upper()
	heading.add_theme_font_size_override("font_size", 19)
	heading.add_theme_color_override("font_color", MechDisplay.SIDE_COLOURS[side])
	box.add_child(heading)
	# UX M3: DEALT and TAKEN are damage points; say so.
	var caption := Label.new()
	caption.text = "Damage dealt / taken / locations lost"
	caption.add_theme_font_size_override("font_size", 12)
	caption.add_theme_color_override("font_color", UiTheme.TEXT_DIM)
	box.add_child(caption)

	var grid := GridContainer.new()
	grid.columns = 6
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", 6)
	box.add_child(grid)

	_header_cell(grid, "MECH", HORIZONTAL_ALIGNMENT_LEFT)
	_header_cell(grid, "DEALT", HORIZONTAL_ALIGNMENT_RIGHT)
	_header_cell(grid, "TAKEN", HORIZONTAL_ALIGNMENT_RIGHT)
	# UX M3: "LOST" read as "lost the mech"; it counts locations.
	_header_cell(grid, "PARTS LOST", HORIZONTAL_ALIGNMENT_RIGHT,
		"Locations lost (armour destroyed)")
	_header_cell(grid, "KILLS", HORIZONTAL_ALIGNMENT_RIGHT)
	_header_cell(grid, "STATUS", HORIZONTAL_ALIGNMENT_RIGHT)

	for s in stats:
		if int(s.side) != side:
			continue
		# UX M2: the top damage dealer of the side is marked in gold, zeros
		# are dimmed, and a destroyed row reads dimmer.
		var row_stats: Array = stats.filter(func(o: Dictionary) -> bool:
			return int(o.side) == side)
		var top_dealt := 0.0
		for o in row_stats:
			top_dealt = maxf(top_dealt, float(o.dealt))
		var dealt := int(round(float(s.dealt)))
		var taken := int(round(float(s.taken)))
		var name_colour := UiTheme.GOLD if float(s.dealt) >= top_dealt and top_dealt > 0.0 \
			else Color(0.94, 0.96, 0.98)
		if not s.survived:
			name_colour = name_colour.darkened(0.35)
		var name_cell := _cell(grid, "%s (%s)" % [s.name, String(s["class"]).to_upper()],
			HORIZONTAL_ALIGNMENT_LEFT, name_colour)
		# UX L4: a long name must not widen the grid past the panel.
		name_cell.custom_minimum_size = Vector2(220, 0)
		name_cell.clip_text = true
		name_cell.tooltip_text = name_cell.text
		_number_cell(grid, dealt, s.survived)
		_number_cell(grid, taken, s.survived)
		_number_cell(grid, int(s.lost), s.survived)
		_number_cell(grid, int(s.kills), s.survived)
		if s.survived:
			_cell(grid, "survived", HORIZONTAL_ALIGNMENT_RIGHT, UiTheme.GREEN)
		else:
			_cell(grid, "destroyed", HORIZONTAL_ALIGNMENT_RIGHT, UiTheme.RED)

	# UX M2: a TOTAL row per side, so "did my light mech matter?" reads at a
	# glance; survivors as "n/N".
	var mine: Array = stats.filter(func(o: Dictionary) -> bool:
		return int(o.side) == side)
	var t_dealt := 0
	var t_taken := 0
	var t_lost := 0
	var t_kills := 0
	var t_alive := 0
	for o in mine:
		t_dealt += int(round(float(o.dealt)))
		t_taken += int(round(float(o.taken)))
		t_lost += int(o.lost)
		t_kills += int(o.kills)
		if o.survived:
			t_alive += 1
	_cell(grid, "TOTAL", HORIZONTAL_ALIGNMENT_LEFT, UiTheme.TEXT_DIM)
	_number_cell(grid, t_dealt, true, true)
	_number_cell(grid, t_taken, true, true)
	_number_cell(grid, t_lost, true, true)
	_number_cell(grid, t_kills, true, true)
	_cell(grid, "%d/%d" % [t_alive, mine.size()], HORIZONTAL_ALIGNMENT_RIGHT, UiTheme.TEXT_DIM)


func _header_cell(grid: GridContainer, text: String, align: int, tooltip: String = "") -> void:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", 12)
	l.add_theme_color_override("font_color", UiTheme.TEXT_DIM)
	if not tooltip.is_empty():
		l.tooltip_text = tooltip
	grid.add_child(l)


func _number_cell(grid: GridContainer, n: int, survived := true, total := false) -> void:
	# UX M2: zeros dim, so they do not read like results; a TOTAL row is dim.
	var colour := UiTheme.TEXT
	if total:
		colour = UiTheme.TEXT_DIM
	elif n == 0:
		colour = UiTheme.TEXT_DIM.lightened(-0.15)
	elif not survived:
		colour = UiTheme.TEXT_DIM
	_cell(grid, str(n), HORIZONTAL_ALIGNMENT_RIGHT, colour)


func _cell(grid: GridContainer, text: String, align: int, colour: Color, size: int = 14) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", colour)
	grid.add_child(l)
	return l


func _build_footer(box: VBoxContainer) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(row)
	if not joiner:
		# UX L7: name the difference; "Play again" and "Same battle again"
		# read alike.
		_add_button(row, "New battle (new seed)", func() -> void: play_again.emit())
		_add_button(row, "Replay this battle (same seed)", func() -> void: same_battle.emit())
	_add_button(row, "Back to start", func() -> void: back_to_start.emit())
	var hint := Label.new()
	# UX M5: the joiner has one button; the hint says what it does.
	hint.text = "Enter or Esc: back to start" if joiner \
		else "Tab: next button   Enter: choose   Esc: back to start"
	hint.add_theme_font_size_override("font_size", 13)
	hint.add_theme_color_override("font_color", UiTheme.TEXT_DIM)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(hint)


## The time the screen opened; buttons ignore their actions for 0.4 s after
## that (UX L7: the summary opens with a button focused while the player may
## still be pressing Enter or Space from the fight).
var _opened_ms := 0


func _add_button(parent: Container, text: String, action: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(230, 44)
	UiTheme.style_button(b)
	# UX L7: the guard lives here, checked at press time (not at connect
	# time), so every press path honours it: clicks, keyboard, emits.
	b.pressed.connect(func() -> void:
		if _guard_until_ms > 0 and Time.get_ticks_msec() < _guard_until_ms:
			return
		action.call())
	parent.add_child(b)
	_buttons.append(b)


func _unhandled_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	if k.keycode == KEY_ESCAPE:
		back_to_start.emit()
		get_viewport().set_input_as_handled()
