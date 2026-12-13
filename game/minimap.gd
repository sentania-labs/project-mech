class_name Minimap
extends Control
## Small overhead map in the command bar: the battlefield square, water, every
## unit as a dot in its side's colour (hollow when destroyed) and the camera.

const HALF_EXTENT := 500.0
const GRID := 40

var runner: BattleRunner
var player_side := 1
var camera_rig: CameraRig
var _terrain: ImageTexture


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_terrain = _bake()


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
		var p := _to_map(runner.display_xz(u), r)
		var c: Color = MechDisplay.SIDE_COLOURS.get(u.side, Color.WHITE)
		if u.destroyed:
			draw_arc(p, 3.0, 0.0, TAU, 10, c.darkened(0.3), 1.0)
		else:
			draw_circle(p, 3.5, c)
	if camera_rig != null:
		var f := _to_map(Vector2(camera_rig.position.x, camera_rig.position.z), r)
		draw_arc(f, 6.0, 0.0, TAU, 14, Color(1, 1, 1, 0.7), 1.0)
