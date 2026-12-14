class_name UiTheme
extends RefCounted
## Colours and panel styles shared by the screens outside the battle scene,
## taken from the command bar (ui/command_bar.gd) and the old result panel.

const BG := Color(0.09, 0.10, 0.12)
const PANEL_BG := Color(0.07, 0.08, 0.10, 0.97)
const PANEL_BORDER := Color(0.28, 0.34, 0.40, 1.0)
const TEXT := Color(0.86, 0.91, 0.95)
const TEXT_DIM := Color(0.66, 0.74, 0.82)
const TEAL := Color(0.46, 0.94, 0.84)
const GOLD := Color(0.94, 0.80, 0.44)
const RED := Color(0.98, 0.42, 0.38)
const GREEN := Color(0.55, 0.90, 0.60)

## A panel in the command bar's style: near-black fill, steel border, 2 px
## top border line, small corner radius.
static func panel_style() -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = PANEL_BG
	s.border_color = PANEL_BORDER
	s.border_width_top = 2
	s.set_corner_radius_all(3)
	s.set_border_width_all(1)
	s.border_width_top = 2
	return s


## A plain button in the command bar's style, `normal` bg with a teal focus
## and hover. `accent` swaps the resting fill for a teal-tinted one (used for
## the side toggles and the selected option).
static func button_style(accent: bool = false) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.13, 0.20, 0.20, 1.0) if accent else Color(0.13, 0.15, 0.18, 1.0)
	s.border_color = TEAL if accent else PANEL_BORDER
	s.set_border_width_all(1)
	s.set_corner_radius_all(2)
	s.content_margin_left = 12.0
	s.content_margin_right = 12.0
	s.content_margin_top = 4.0
	s.content_margin_bottom = 4.0
	return s


static func style_button(b: Button, accent: bool = false) -> void:
	b.add_theme_stylebox_override("normal", button_style(accent))
	var hover := button_style(accent)
	hover.bg_color = hover.bg_color.lightened(0.08)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	var focus := button_style(accent)
	focus.border_width_top = 2
	focus.border_color = TEAL
	b.add_theme_stylebox_override("focus", focus)
	b.add_theme_color_override("font_color", TEXT)
	b.add_theme_color_override("font_focus_color", TEXT)
	b.add_theme_font_size_override("font_size", 16)


## A toggle's pressed style (UX H2): the accent look even when the button is
## styled plain, so a selected side toggle stays teal-bordered while
## unselected, and unlike the hover it must not be focus-dependent.
static func toggle_pressed_style() -> StyleBoxFlat:
	var s := button_style(true)
	s.bg_color = s.bg_color.darkened(0.02)
	return s
