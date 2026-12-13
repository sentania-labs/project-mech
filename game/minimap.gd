class_name Minimap
extends Control
## Small overhead map in the command bar: the battlefield square, water, every
## unit as a dot in its side's colour (hollow when destroyed) and the camera.

const HALF_EXTENT := 500.0
const GRID := 40

var runner: BattleRunner
var player_side := 1
## Left-click moves the camera here, right-click orders the selected units
## here. The host (battle_scene) wires these; both may stay null (spectate).
var camera_rig: CameraRig
var on_camera_target: Callable = Callable()
var on_order_target: Callable = Callable()
var _terrain: ImageTexture


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_minimap_clicked.connect(_on_map_clicked)
	_terrain = _bake()


signal _minimap_clicked(world: Vector2, button: MouseButton)


## World XZ under a minimap-local point, or null when the point is not on
## the map square.
func map_point_to_world(local: Vector2):
	var r := _map_rect()
	if r.size.x <= 4.0 or not r.has_point(local):
		return null
	var t := (local - r.position) / r.size
	return (t * 2.0 - Vector2.ONE) * HALF_EXTENT


func _on_map_clicked(local: Vector2, button: MouseButton) -> void:
	var world = map_point_to_world(local)
	if world == null:
		return
	# Report the point the outcome can actually reach, so a click in the
	# outermost strips (the map draws to 500 m, the camera stops at its
	# bounds and the sink clamps at 485 m) never promises a place the
	# battle would silently pull back in.
	var bounds := actionable_world_bounds()
	world = world.clamp(bounds[0], bounds[1])
	if button == MOUSE_BUTTON_LEFT and camera_rig != null:
		camera_rig.set_focus(world)
		return
	if button == MOUSE_BUTTON_RIGHT and on_order_target.is_valid():
		on_order_target.call(world)


## True when a screen point sits over the map square: the battle scene uses
## it to decide whether the wheel over the minimap zooms the camera or stays
## with the map.
func has_map_point(screen_pos: Vector2) -> bool:
	return map_point_to_world(screen_pos) != null


## The world XZ range both click outcomes can actually reach: the camera's
## pan bounds on the left, the order sink's field clamp on the right. The
## map itself draws the full 500 m half-extent, but the outermost strips
## (past 480 m out, past the sink's 485 m clamp) can never be focused on or
## ordered to, so clicks there report the nearest reachable point instead of
## a point the battle would silently pull back in.
func actionable_world_bounds() -> Array[Vector2]:
	var lo := Vector2(-HALF_EXTENT, -HALF_EXTENT)
	var hi := Vector2(HALF_EXTENT, HALF_EXTENT)
	if camera_rig != null:
		lo = lo.max(camera_rig.bounds_min)
		hi = hi.min(camera_rig.bounds_max)
	var sink_lim := BattleCommandSink.clamp_to_field(Vector2(HALF_EXTENT, HALF_EXTENT))
	lo = lo.max(-sink_lim)
	hi = hi.min(sink_lim)
	return [lo, hi]


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed and (mb.button_index == MOUSE_BUTTON_LEFT or mb.button_index == MOUSE_BUTTON_RIGHT):
		_minimap_clicked.emit(mb.position, mb.button_index)
		accept_event()


func _bake() -> ImageTexture:
	if runner == null:
		return null
	var img := Image.create(GRID, GRID, false, Image.FORMAT_RGB8)
	for j in GRID:
		for i in GRID:
			var x := (i + 0.5) / GRID * 2.0 * HALF_EXTENT - HALF_EXTENT
			var z := (j + 0.5) / GRID * 2.0 * HALF_EXTENT - HALF_EXTENT
			var c := Color(0.16, 0.2, 0.17)
			if float(runner.ground.water_depth_at(x, z)) > 0.0:
				c = Color(0.12, 0.22, 0.32)
			else:
				var h := clampf(float(runner.ground.height_at(x, z)) / 80.0, 0.0, 1.0)
				c = c.lerp(Color(0.42, 0.4, 0.34), h)
			img.set_pixel(i, j, c)
	return ImageTexture.create_from_image(img)


func _process(_delta: float) -> void:
	queue_redraw()


## Where the camera looks in map XZ (null without a rig).
func camera_focus_xz():
	if camera_rig == null:
		return null
	return Vector2(camera_rig.position.x, camera_rig.position.z)


func _map_rect() -> Rect2:
	var s := minf(size.x, size.y) - 8.0
	return Rect2((size - Vector2(s, s)) * 0.5, Vector2(s, s))


func _to_map(xz: Vector2, r: Rect2) -> Vector2:
	return r.position + (xz + Vector2.ONE * HALF_EXTENT) / (2.0 * HALF_EXTENT) * r.size


func _draw() -> void:
	if runner == null or runner.battle == null:
		return
	var r := _map_rect()
	if r.size.x <= 4.0:
		return
	if _terrain != null:
		draw_texture_rect(_terrain, r, false)
	draw_rect(r, Color(0.4, 0.46, 0.5), false, 1.0)
	for u in runner.battle.units:
		# Enemy units appear only once the player's side has spotted them.
		if u.side != player_side and not runner.battle.is_spotted(player_side, u):
			continue
		var p := _to_map(runner.display_xz(u), r)
		var c: Color = MechDisplay.SIDE_COLOURS.get(u.side, Color.WHITE)
		if u.destroyed:
			draw_arc(p, 3.0, 0.0, TAU, 10, c.darkened(0.3), 1.0)
		else:
			draw_circle(p, 3.5, c)
	if camera_rig != null:
		var focus = camera_focus_xz()
		if focus != null:
			var f := _to_map(focus, r)
			# A 2px ring: the map is a click target, and the marker must
			# stand out on the small square.
			draw_arc(f, 6.0, 0.0, TAU, 14, Color(1, 1, 1, 0.85), 2.0)
