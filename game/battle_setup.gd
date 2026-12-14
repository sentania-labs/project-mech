class_name BattleSetup
extends Control
## scenes/battle_setup.tscn: the battle setup screen, reached from the start
## screen's play buttons. Choose the side you command, see both squads (read
## from the data files) and a seed, then start the battle. Keyboard: Tab
## moves, Enter chooses, Esc goes back.

const CLASSES: Array[String] = ["light", "medium", "heavy", "assault"]
const DataLoader = preload("res://data/loader.gd")

## What the Start button passes to the battle.
var player_side := 1
var seed_value := 7
var both_auto := false

var _side_buttons: Array[Button] = []
var _seed_field: LineEdit
var _seed_error: Label
var _start_button: Button
var _squad_titles: Dictionary = {}  # side -> Label
## side -> PanelContainer, for the chosen side's border tint (UX H2).
var _squad_panels: Dictionary = {}
## One group for the two side toggles (review finding 7: each had its own
## group, so choosing side one while side two was selected left both
## pressed).
var _side_group := ButtonGroup.new()


func _exit_tree() -> void:
	# Review finding 9: the group is a RefCounted held by this screen; the
	# scene frees it with the screen, but a stand-in that never entered the
	# tree (the summary's fallback setup) would leak it, so release it here.
	_side_group = null
## The loader result for this screen, shared by the squad panels.
var _data: Dictionary = {}

signal setup_confirmed()
signal setup_cancelled()

## Guards against confirming or cancelling twice: the Start button's own
## Enter, the seed field's text_submitted and the unhandled-key fallback can
## all fire for one key press.
var _done := false


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = UiTheme.BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 28)
	margin.add_theme_constant_override("margin_right", 28)
	margin.add_theme_constant_override("margin_top", 22)
	margin.add_theme_constant_override("margin_bottom", 22)
	add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	margin.add_child(box)

	_build_header(box)
	_build_options(box)
	_build_squads(box)
	_refresh_squad_borders()
	_build_footer(box)
	# Focus starts on the selected side's toggle, so Enter on open confirms
	# that choice (review finding 7 / UX M8). In auto mode the side toggles
	# are hidden, so focus starts on the seed field (Enter there confirms).
	var selected := 0
	for i in _side_buttons.size():
		if _side_buttons[i].button_pressed:
			selected = i
			break
	if both_auto:
		_seed_field.grab_focus()
	else:
		_side_buttons[selected].grab_focus()


func _build_header(box: VBoxContainer) -> void:
	var head := HBoxContainer.new()
	box.add_child(head)
	var title := Label.new()
	title.text = "BATTLE SETUP"
	title.add_theme_font_size_override("font_size", 30)
	title.add_theme_color_override("font_color", Color(0.92, 0.94, 0.96))
	head.add_child(title)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	var hint := Label.new()
	# UX M8: name what Enter does where it matters.
	hint.text = "Tab: next   Enter: choose (in the seed field: start)   Esc: back"
	hint.add_theme_font_size_override("font_size", 13)
	hint.add_theme_color_override("font_color", UiTheme.TEXT_DIM)
	hint.size_flags_vertical = Control.SIZE_SHRINK_END
	head.add_child(hint)
	var sub := Label.new()
	# UX H1: an automatic battle has no side to choose.
	sub.text = "Pick a seed and watch the battle." if both_auto \
		else "Choose the side you command and a battle seed."
	sub.add_theme_font_size_override("font_size", 15)
	sub.add_theme_color_override("font_color", UiTheme.TEXT_DIM)
	box.add_child(sub)


func _build_options(box: VBoxContainer) -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UiTheme.panel_style())
	box.add_child(panel)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 28)
	panel.add_child(row)

	var side_box := VBoxContainer.new()
	side_box.name = "SideBox"
	row.add_child(side_box)
	side_box.add_child(_field_label("SIDE"))
	var side_row := HBoxContainer.new()
	side_row.add_theme_constant_override("separation", 8)
	side_box.add_child(side_row)
	_add_toggle(side_row, "Side one", 1)
	_add_toggle(side_row, "Side two", 2)
	# UX H1: in a fully automatic battle nobody commands a side; the header
	# already says so, the selector and the opponent line would lie.
	side_box.visible = not both_auto
	for b in _side_buttons:
		b.visible = not both_auto

	var foe_box := VBoxContainer.new()
	row.add_child(foe_box)
	if both_auto:
		# UX H1: both sides receive automatic orders; nobody watches a foe.
		foe_box.add_child(_field_label("OPPONENT"))
		var both_row := HBoxContainer.new()
		both_row.add_theme_constant_override("separation", 8)
		foe_box.add_child(both_row)
		var auto_badge := Label.new()
		auto_badge.text = "BOTH SIDES: AUTOMATIC"
		auto_badge.add_theme_font_size_override("font_size", 14)
		auto_badge.add_theme_color_override("font_color", UiTheme.GOLD)
		auto_badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		both_row.add_child(auto_badge)
		var watch_text := Label.new()
		watch_text.text = "you watch"
		watch_text.add_theme_font_size_override("font_size", 14)
		watch_text.add_theme_color_override("font_color", UiTheme.TEXT)
		watch_text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		both_row.add_child(watch_text)
	else:
		foe_box.add_child(_field_label("OPPONENT"))
		var foe_row := HBoxContainer.new()
		foe_row.add_theme_constant_override("separation", 8)
		foe_box.add_child(foe_row)
		var foe_badge := Label.new()
		foe_badge.text = "AUTOMATIC"
		foe_badge.add_theme_font_size_override("font_size", 14)
		foe_badge.add_theme_color_override("font_color", UiTheme.GOLD)
		foe_badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		foe_row.add_child(foe_badge)
		var foe_text := Label.new()
		foe_text.text = "computer orders the other side"
		foe_text.add_theme_font_size_override("font_size", 14)
		foe_text.add_theme_color_override("font_color", UiTheme.TEXT)
		foe_text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		foe_row.add_child(foe_text)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)

	var seed_box := VBoxContainer.new()
	row.add_child(seed_box)
	seed_box.add_child(_field_label("SEED"))
	var seed_row := HBoxContainer.new()
	seed_row.add_theme_constant_override("separation", 8)
	seed_box.add_child(seed_row)
	_seed_field = LineEdit.new()
	_seed_field.name = "SeedField"
	# UX M7: a bare dark rectangle did not read as an input. Panel style,
	# teal on focus, the Random button's height.
	_seed_field.custom_minimum_size = Vector2(110, 36)
	_seed_field.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_seed_field.max_length = 10
	_seed_field.add_theme_font_size_override("font_size", 16)
	_seed_field.add_theme_stylebox_override("normal", _field_style(false))
	_seed_field.add_theme_stylebox_override("focus", _field_style(true))
	_seed_field.text = str(seed_value)
	# Digits only, so no input is silently rewritten (review finding 8 /
	# UX M6): "abc", "-5" and "9223372036854775807" cannot get in. Filtered
	# at the key-event level (text_changed does not fire for programmatic
	# sets, and _start/_roll_seed cover the rest).
	_seed_field.gui_input.connect(_on_seed_gui_input)
	# Enter while editing confirms (review finding 7: it used to end editing
	# and leave the screen open).
	_seed_field.text_submitted.connect(func(_t: String) -> void: _start())
	seed_row.add_child(_seed_field)
	var rnd := Button.new()
	rnd.name = "RandomButton"
	rnd.text = "Random"
	rnd.tooltip_text = "Draw a new random seed"
	UiTheme.style_button(rnd)
	rnd.pressed.connect(_roll_seed)
	seed_row.add_child(rnd)
	_seed_error = Label.new()
	_seed_error.name = "SeedError"
	_seed_error.add_theme_font_size_override("font_size", 13)
	_seed_error.add_theme_color_override("font_color", UiTheme.RED)
	_seed_error.visible = false
	seed_box.add_child(_seed_error)


## Keep the seed field to digits only (review finding 8): printable keys
## outside 0-9 never reach the LineEdit; Backspace, arrows and Enter pass.
func _on_seed_gui_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo or k.is_command_or_control_pressed():
		return
	var special := [KEY_BACKSPACE, KEY_ENTER, KEY_KP_ENTER, KEY_TAB, \
		KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_HOME, KEY_END] \
		as Array
	if k.keycode in special:
		return
	var c := k.unicode
	if c == 0 or c < "0".unicode_at(0) or c > "9".unicode_at(0):
		_seed_field.accept_event()


## Review finding 8 / UX M6: when the field does not hold a usable seed,
## say so in red instead of silently starting seed 7.
func _show_seed_error(show: bool) -> void:
	if _seed_error != null:
		_seed_error.visible = show


func _build_squads(box: VBoxContainer) -> void:
	_data = DataLoader.load_all()
	for e in _data.errors:
		push_error(e)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(row)
	_squad_panel(row, 1)
	_squad_panel(row, 2)


func _build_footer(box: VBoxContainer) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.alignment = BoxContainer.ALIGNMENT_END
	box.add_child(row)
	var back := Button.new()
	back.name = "BackButton"
	back.text = "Back"
	back.custom_minimum_size = Vector2(140, 42)
	UiTheme.style_button(back)
	back.pressed.connect(_go_back)
	row.add_child(back)
	_start_button = Button.new()
	_start_button.name = "StartButton"
	# UX H1 / L7: in an automatic battle the button offers a watch.
	_start_button.text = "Watch" if both_auto else "Start"
	_start_button.custom_minimum_size = Vector2(140, 42)
	UiTheme.style_button(_start_button, true)
	_start_button.pressed.connect(_start)
	row.add_child(_start_button)


func _field_label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 12)
	l.add_theme_color_override("font_color", UiTheme.TEXT_DIM)
	return l


## UX M7: the seed field's style: the panel style, teal border on focus.
static func _field_style(focused: bool) -> StyleBoxFlat:
	var s := UiTheme.panel_style()
	if focused:
		s.border_color = UiTheme.TEAL
		s.border_width_top = 2
	return s


func _add_toggle(parent: Container, text: String, side: int) -> void:
	var b := Button.new()
	b.name = "Side%dButton" % side
	b.text = text
	b.toggle_mode = true
	b.button_group = _side_group
	b.custom_minimum_size = Vector2(110, 36)
	UiTheme.style_button(b)
	# UX H2: the selected toggle keeps the teal accent once focus moves.
	b.add_theme_stylebox_override("pressed", UiTheme.toggle_pressed_style())
	b.button_pressed = side == player_side
	b.toggled.connect(func(on: bool) -> void:
		if on:
			player_side = side
			_refresh_squad_titles()
			_refresh_squad_borders())
	# Enter on a focused toggle chooses that side; it must not fall through
	# to the unhandled-key fallback, which confirms the setup (review
	# finding 7: Enter on the side-two toggle started the battle). Left and
	# Right move between the two toggles (UX M8: they were separate focus
	# stops and arrows did nothing).
	b.gui_input.connect(func(event: InputEvent) -> void:
		var k := event as InputEventKey
		if k == null or not k.pressed or k.echo:
			return
		if k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER:
			# The base class fires "action_press" on Enter (toggle_mode
			# buttons only), which neither toggles nor presses: choose
			# the side directly (same path as a click).
			b.button_pressed = true
			b.pressed.emit()
			accept_event()
		elif k.keycode == KEY_LEFT or k.keycode == KEY_RIGHT:
			var i := _side_buttons.find(b)
			if i >= 0 and _side_buttons.size() > 1:
				var j := (i + 1) % _side_buttons.size() if k.keycode == KEY_RIGHT \
					else (i - 1 + _side_buttons.size()) % _side_buttons.size()
				_side_buttons[j].button_pressed = true
				_side_buttons[j].grab_focus()
				accept_event())
	parent.add_child(b)
	_side_buttons.append(b)


## One side's squad list: a panel with the four units' name, class, tonnage,
## top speed and weapons.
func _squad_panel(parent: Container, side: int) -> void:
	var units: Dictionary = _data.get("units", {})
	var panel := PanelContainer.new()
	panel.name = "SquadPanel%d" % side
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", UiTheme.panel_style())
	parent.add_child(panel)
	_squad_panels[side] = panel
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	box.add_theme_constant_override("margin_left", 12)
	box.add_theme_constant_override("margin_right", 12)
	box.add_theme_constant_override("margin_top", 8)
	box.add_theme_constant_override("margin_bottom", 8)
	panel.add_child(box)

	var title := Label.new()
	title.name = "SquadTitle"
	title.add_theme_font_size_override("font_size", 19)
	title.add_theme_color_override("font_color", MechDisplay.SIDE_COLOURS[side])
	box.add_child(title)
	_squad_titles[side] = title
	_refresh_squad_titles()

	# UX L1/L2: the rows had no column headers and the speed read as a bare
	# number. A dim header row; its right-aligned columns line up with
	# _unit_line's stat labels.
	var headers := HBoxContainer.new()
	headers.add_theme_constant_override("separation", 10)
	box.add_child(headers)
	var mech_head := Label.new()
	mech_head.text = "MECH"
	mech_head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var mass_head := Label.new()
	mass_head.text = "MASS"
	mass_head.custom_minimum_size = Vector2(70, 0)
	mass_head.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var speed_head := Label.new()
	speed_head.text = "SPEED"
	speed_head.custom_minimum_size = Vector2(90, 0)
	speed_head.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	for h in [mech_head, mass_head, speed_head]:
		h.add_theme_font_size_override("font_size", 11)
		h.add_theme_color_override("font_color", UiTheme.TEXT_DIM)
		headers.add_child(h)

	for cls in CLASSES:
		var def: Dictionary = units.get("%s_0%d" % [cls, side], {})
		if def.is_empty():
			continue
		var line := _unit_line(def)
		box.add_child(line)
		box.add_child(HSeparator.new())


func _unit_line(def: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)

	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 0)
	row.add_child(left)
	var name_lbl := Label.new()
	name_lbl.text = String(def.get("display_name", "?"))
	name_lbl.add_theme_font_size_override("font_size", 16)
	name_lbl.add_theme_color_override("font_color", Color(0.94, 0.96, 0.98))
	# UX L3: a long name must not widen the row past the panel.
	name_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_lbl.tooltip_text = name_lbl.text
	left.add_child(name_lbl)
	var weapons := _weapon_list(def)
	var w_lbl := Label.new()
	w_lbl.text = "no weapons" if weapons.is_empty() else ", ".join(weapons)
	w_lbl.add_theme_font_size_override("font_size", 12)
	w_lbl.add_theme_color_override("font_color", UiTheme.TEXT_DIM)
	# UX L3: a long weapon list wraps instead of pushing the row wider.
	w_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	w_lbl.tooltip_text = w_lbl.text
	left.add_child(w_lbl)

	var cls := Label.new()
	cls.text = String(def.get("class", "?")).to_upper()
	cls.add_theme_font_size_override("font_size", 12)
	cls.add_theme_color_override("font_color", UiTheme.GOLD)
	cls.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(cls)

	var ton := _stat_label("%s t" % str(def.get("mass", "?")))
	row.add_child(ton)
	# UX L2: the speed column read as a bare number; "top" says what it is.
	var spd := _stat_label("top %s m/s" % str(def.get("top_speed", "?")))
	spd.custom_minimum_size = Vector2(90, 0)
	row.add_child(spd)
	return row


static func _stat_label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.custom_minimum_size = Vector2(70, 0)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	l.add_theme_font_size_override("font_size", 14)
	l.add_theme_color_override("font_color", UiTheme.TEXT)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return l


## Display names of the unit's weapons, repeats kept with an " xN" count.
func _weapon_list(def: Dictionary) -> Array[String]:
	var weapons: Dictionary = _data.get("weapons", {})
	var names: Array[String] = []
	var counts: Dictionary = {}
	var order: Array[String] = []
	for mount in def.get("weapon_mounts", []):
		var wid := String(mount.get("weapon_id", ""))
		var w: Dictionary = weapons.get(wid, {})
		var display := String(w.get("display_name", wid))
		if counts.has(display):
			counts[display] = int(counts[display]) + 1
		else:
			counts[display] = 1
			order.append(display)
	for display in order:
		var n := int(counts[display])
		names.append(display if n == 1 else "%s x%d" % [display, n])
	return names


func _refresh_squad_titles() -> void:
	for side in _squad_titles:
		var title: Label = _squad_titles[side]
		# UX H1: in an automatic battle nobody commands a side; the "(you
		# command)" marker would lie.
		title.text = ResultPanel.side_name(side).to_upper() + (
			"" if both_auto else ("  (you command)" if side == player_side else ""))


## UX H2: tint each squad panel's border with its side colour, so the chosen
## side shows in the squad list once focus leaves the toggles.
func _refresh_squad_borders() -> void:
	for side in _squad_panels:
		var panel: PanelContainer = _squad_panels[side]
		var s := UiTheme.panel_style()
		s.border_color = MechDisplay.SIDE_COLOURS[side]
		panel.add_theme_stylebox_override("panel", s)


func _roll_seed() -> void:
	_seed_field.text = str(randi() % 1000000)


## The chosen seed, clamped to a positive int; falls back to 7 when the field
## does not hold one.
static func parse_seed(text: String) -> int:
	var t := ""
	for c in text.strip_edges():
		if c >= "0" and c <= "9":
			t += c
	if t.is_valid_int() and int(t) > 0:
		return int(t)
	return 7


## True when the field holds a seed the battle will actually use (review
## finding 8: the field now only takes digits, but empty is still unusable).
func seed_is_valid() -> bool:
	var t := ""
	for c in _seed_field.text:
		if c >= "0" and c <= "9":
			t += c
	return t.is_valid_int() and int(t) > 0


func _start() -> void:
	if _done:
		return
	_show_seed_error(false)
	if not seed_is_valid():
		# Refuse and say so instead of silently starting seed 7.
		_show_seed_error(true)
		_seed_field.grab_focus()
		return
	_done = true
	seed_value = parse_seed(_seed_field.text)
	setup_confirmed.emit.call_deferred()


func _go_back() -> void:
	if _done:
		return
	_done = true
	setup_cancelled.emit.call_deferred()


func _unhandled_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	if k.keycode == KEY_ESCAPE:
		setup_cancelled.emit.call_deferred()
		if is_inside_tree():
			get_viewport().set_input_as_handled()
	elif k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER:
		# The seed field confirms through text_submitted (it consumes Enter
		# while editing); a toggle consumes it as a press. This branch is
		# the fallback for when nothing focused takes the key.
		_start()
		get_viewport().set_input_as_handled()
