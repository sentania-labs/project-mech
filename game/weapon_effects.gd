class_name WeaponEffects
extends Node3D
## Draws weapon fire from the battle's events: a beam or tracer line for
## instant weapons, a visible projectile for travelling ones, a flash where a
## shot hits and a dust puff where one misses. Purely visual.

const KIND_COLOURS := {
	"energy": Color(0.45, 0.95, 1.0),
	"ballistic": Color(1.0, 0.86, 0.35),
	"missile": Color(1.0, 0.6, 0.25),
}
const BEAM_TIME := 0.22
const TRACER_TIME := 0.12
## Seconds between the visible shots of one salvo.
const SALVO_GAP := 0.07
## Seconds between the impact flashes of rounds that land on the same step.
const IMPACT_GAP := 0.03
## Rounds of a travelling salvo leave within this fraction of the flight time,
## so every round still arrives on the step the battle lands it.
const SALVO_SPREAD := 0.5
const FLASH_TIME := 0.32
const PUFF_TIME := 0.6

var runner: BattleRunner
## unit id -> MechDisplay
var displays: Dictionary = {}

var _items: Array[Dictionary] = []
## unit id -> the torso twist of its latest weapon_fired event: the shot's
## lines and rounds leave from the gun as it was when the battle fired.
var _fired_twist: Dictionary = {}
var _box: BoxMesh
var _sphere: SphereMesh
var _materials: Dictionary = {}


func _init() -> void:
	_box = BoxMesh.new()
	_box.size = Vector3.ONE
	_sphere = SphereMesh.new()
	_sphere.radius = 0.5
	_sphere.height = 1.0
	_sphere.radial_segments = 10
	_sphere.rings = 5


func on_events(events: Array[Dictionary]) -> void:
	for i in events.size():
		var e := events[i]
		match e.type:
			"weapon_fired":
				_fired_twist[int(e.unit)] = float(e.get("twist", NAN))
				if float(e.travel_time) > 0.0:
					_spawn_projectiles(e)
			"shot_landed":
				var loc := "torso"
				if i + 1 < events.size() and events[i + 1].type == "hit":
					loc = String(events[i + 1].location)
				var at := target_point(int(e.target), loc)
				if float(e.flight_time) <= 0.0:
					_spawn_line(int(e.unit), int(e.mount), at, shot_index(events, i))
					_spawn_flash(at, _kind(String(e.weapon)), shot_index(events, i) * SALVO_GAP)
				else:
					# The round arrives now (its flight ends at the landing step):
					# finish it on the location it hit, flash there.
					_land_round(int(e.unit), int(e.mount), loc)
					_spawn_flash(at, _kind(String(e.weapon)), shot_index(events, i) * IMPACT_GAP)
			"shot_missed":
				var miss := miss_point(int(e.unit), int(e.target), shot_index(events, i))
				if float(e.flight_time) <= 0.0:
					_spawn_line(int(e.unit), int(e.mount), miss, shot_index(events, i))
					_spawn_puff(miss, shot_index(events, i) * SALVO_GAP)
				else:
					_spawn_puff(miss, shot_index(events, i) * IMPACT_GAP)


## Which shot of its salvo event `i` is (0 for the first of that mount this batch).
func shot_index(events: Array[Dictionary], i: int) -> int:
	var n := 0
	for j in i:
		var o := events[j]
		if (o.type == "shot_landed" or o.type == "shot_missed") and o.unit == events[i].unit and o.mount == events[i].mount:
			n += 1
	return n


func _kind(weapon_id: String) -> String:
	var w: Dictionary = runner.weapons.get(weapon_id, {})
	return String(w.get("kind", "ballistic"))


func _display(uid: int) -> MechDisplay:
	return displays.get(uid) as MechDisplay


func target_point(uid: int, loc: String) -> Vector3:
	var d := _display(uid)
	return d.location_point(loc) if d != null else Vector3.ZERO


func muzzle(uid: int, mount: int) -> Vector3:
	var d := _display(uid)
	var u := runner.battle.get_unit(uid)
	if d == null or u == null:
		return Vector3.ZERO
	return d.muzzle_point(String(u.weapons[mount].location), float(_fired_twist.get(uid, NAN)))


## A deterministic point near the target where a miss goes: on the ground a
## few metres beside or behind it.
func miss_point(shooter: int, target: int, index: int) -> Vector3:
	var t := _display(target)
	var s := _display(shooter)
	if t == null or s == null:
		return Vector3.ZERO
	var dir := t.global_position - s.global_position
	dir.y = 0.0
	dir = dir.normalized() if dir.length() > 0.01 else Vector3.FORWARD
	var across := Vector3(-dir.z, 0.0, dir.x)
	var spread := (t.radius + 3.0) * (1.0 if (runner.battle.step_count + index) % 2 == 0 else -1.0)
	var p := t.global_position + across * spread + dir * (4.0 + 3.0 * (index % 3))
	p.y = float(runner.ground.height_at(p.x, p.z))
	return p


func _spawn_line(shooter: int, mount: int, to: Vector3, index: int) -> void:
	var u := runner.battle.get_unit(shooter)
	if u == null:
		return
	var kind := _kind(String(u.weapons[mount].weapon_id))
	var from := muzzle(shooter, mount)
	var m := MeshInstance3D.new()
	m.mesh = _box
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.material_override = _material(kind).duplicate()
	var width := 0.45 if kind == "energy" else 0.22
	_place_between(m, from, to, width)
	m.visible = false
	add_child(m)
	_items.append({"node": m, "delay": index * SALVO_GAP, "life": BEAM_TIME if kind == "energy" else TRACER_TIME,
		"age": 0.0, "kind": "line"})


func _spawn_projectiles(e: Dictionary) -> void:
	var kind := _kind(String(e.weapon))
	var shooter := int(e.unit)
	var target := int(e.target)
	var mount := int(e.mount)
	# The battle has already rolled each shot; draw hits at the target and misses beside it.
	var rolls: Array[bool] = []
	for s in runner.battle.shots:
		if s.unit == shooter and s.mount == mount and absf(float(s.fired_at) - runner.battle.time()) < 1e-6:
			rolls.append(bool(s.hit))
	var n := int(e.shots)
	var travel := float(e.travel_time)
	for i in n:
		var m := MeshInstance3D.new()
		m.mesh = _box
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		m.material_override = _material(kind)
		m.visible = false
		add_child(m)
		var hit := rolls[i] if i < rolls.size() else true
		var delay := round_delay(i, n, travel)
		_items.append({"node": m, "kind": "projectile", "delay": delay, "age": 0.0,
			"life": travel - delay, "from": muzzle(shooter, mount), "shooter": shooter,
			"target": target, "mount": mount, "hit": hit, "index": i, "weapon_kind": kind,
			"loc": "torso", "landed": false, "miss_at": miss_point(shooter, target, i)})


## Launch delay of round `i` of `n` in a salvo flying `travel` seconds: rounds
## leave one after another but all arrive by `travel`, when the battle lands them.
static func round_delay(i: int, n: int, travel: float) -> float:
	if n <= 1:
		return 0.0
	return i * minf(SALVO_GAP, travel * SALVO_SPREAD / (n - 1))


## The battle landed a round from `shooter`'s `mount` on `loc`: the oldest
## round of that mount still flying ends there.
func _land_round(shooter: int, mount: int, loc: String) -> void:
	for it in _items:
		if it.kind == "projectile" and not it.landed and it.shooter == shooter and it.mount == mount and it.hit:
			it.landed = true
			it.loc = loc
			it.age = maxf(float(it.age), float(it.life) - 1e-3)
			it.delay = 0.0
			return


## Where a round is at fraction `k` of its flight.
func round_point(it: Dictionary, k: float) -> Vector3:
	var to: Vector3 = target_point(it.target, it.loc) if it.hit else it.miss_at
	var from: Vector3 = it.from
	var p := from.lerp(to, k)
	# Missiles climb a little and come down on the target.
	if it.weapon_kind == "missile":
		p.y += sin(k * PI) * minf(18.0, from.distance_to(to) * 0.06)
	return p


func _spawn_flash(at: Vector3, kind: String, delay: float) -> void:
	var m := MeshInstance3D.new()
	m.mesh = _sphere
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := _material("flash").duplicate() as StandardMaterial3D
	if kind == "energy":
		mat.albedo_color = Color(0.7, 1.0, 1.0, 1.0)
	m.material_override = mat
	m.position = at
	m.visible = false
	add_child(m)
	_items.append({"node": m, "kind": "flash", "delay": delay, "age": 0.0, "life": FLASH_TIME})


func _spawn_puff(at: Vector3, delay: float) -> void:
	var m := MeshInstance3D.new()
	m.mesh = _sphere
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.material_override = _material("dust").duplicate()
	m.position = at
	m.visible = false
	add_child(m)
	_items.append({"node": m, "kind": "puff", "delay": delay, "age": 0.0, "life": PUFF_TIME})


## Aged by the battle's own clock (BattleRunner.clock_delta), never by frame
## time: a paused battle freezes beams, bolts and flashes where they are, and
## x2 runs them at double. `advance` keeps the explicit hook tests use.
func _process(_delta: float) -> void:
	pass


func advance(delta: float) -> void:
	var keep: Array[Dictionary] = []
	for it in _items:
		var m: MeshInstance3D = it.node
		if it.delay > 0.0:
			it.delay -= delta
			if it.delay > 0.0:
				keep.append(it)
				continue
		it.age += delta
		var k: float = it.age / maxf(float(it.life), 1e-3)
		if k >= 1.0:
			m.queue_free()
			continue
		m.visible = true
		match it.kind:
			"line":
				_fade(m, 1.0 - k)
			"flash":
				m.scale = Vector3.ONE * lerpf(1.2, 4.5, sqrt(k))
				_fade(m, 1.0 - k)
			"puff":
				m.scale = Vector3(1.0, 0.6, 1.0) * lerpf(1.0, 5.0, sqrt(k))
				_fade(m, 0.7 * (1.0 - k))
			"projectile":
				var p := round_point(it, k)
				var ahead := round_point(it, minf(k + 0.02, 1.0))
				if ahead.distance_to(p) < 1e-3:
					ahead = p + (round_point(it, 1.0) - (it.from as Vector3)).normalized()
				var length := 2.4 if it.weapon_kind == "missile" else 3.2
				var width := 0.5 if it.weapon_kind == "missile" else 0.35
				var dir := (ahead - p).normalized()
				# Once moving, point along where it actually went (its target
				# may have moved or fallen since the curve was planned).
				if it.has("prev") and p.distance_to(it.prev) > 0.05:
					dir = (p - (it.prev as Vector3)).normalized()
				it.prev = p
				# A bolt `length` long centred on the round, along its path.
				m.transform = segment_transform(p - dir * length * 0.5, p + dir * length * 0.5, width)
		keep.append(it)
	_items = keep


func active_count() -> int:
	return _items.size()


static func _place_between(m: MeshInstance3D, from: Vector3, to: Vector3, width: float) -> void:
	m.transform = segment_transform(from, to, width)


## Transform that turns the unit cube (BoxMesh 1x1x1 at the origin) into a bar
## `width` thick from `from` to `to`. The scale is applied in the bar's own
## axes (basis * scale), so its ends land exactly on the two points.
static func segment_transform(from: Vector3, to: Vector3, width: float) -> Transform3D:
	var d := to - from
	var length := d.length()
	if length < 1e-4:
		return Transform3D(Basis.from_scale(Vector3.ONE * width), from)
	var up := Vector3.UP if absf(d.normalized().y) < 0.99 else Vector3.RIGHT
	return Transform3D(Basis.looking_at(d, up) * Basis.from_scale(Vector3(width, width, length)), (from + to) * 0.5)


static func _fade(m: MeshInstance3D, a: float) -> void:
	var mat := m.material_override as StandardMaterial3D
	if mat != null:
		var c := mat.albedo_color
		mat.albedo_color = Color(c.r, c.g, c.b, clampf(a, 0.0, 1.0))


func _material(kind: String) -> StandardMaterial3D:
	if _materials.has(kind):
		return _materials[kind]
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	match kind:
		"flash":
			mat.albedo_color = Color(1.0, 0.9, 0.55, 1.0)
		"dust":
			mat.albedo_color = Color(0.55, 0.5, 0.42, 0.7)
		_:
			mat.albedo_color = KIND_COLOURS.get(kind, Color.WHITE)
	_materials[kind] = mat
	return mat
