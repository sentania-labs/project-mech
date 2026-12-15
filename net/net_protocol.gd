class_name NetProtocol
extends RefCounted
## The LAN wire format and its checks. Everything here is plain data: no
## nodes, no sockets. Every packet is one Dictionary encoded with NetCodec
## and is checked field by field on arrival. Anything that fails a check is
## dropped whole.
##
## Packets (key "t" names the type):
##   joiner -> host: hello, prove, order, pause, resume, bye
##   host -> joiner: welcome, challenge, reject, start, state, events, result,
##                   session, bye
##
## Taking a seat back uses the session token as a shared key and never sends
## it: the joiner says hello with a fresh nonce, the host answers with its
## own nonce and an HMAC proving it holds the token, the joiner checks that
## and answers with an HMAC over both nonces. Only the first welcome in the
## lobby carries the token.

const DEFAULT_PORT := 24860
## UDP port the host announces itself on.
const DISCOVERY_PORT := 24861
## Bump when the packets change. 4: weapon_fired carries the torso twist the
## shot was fired with (the joiner's shot pose uses it). 3: move orders carry a pace (own / together
## walking / together running) and units carry their movement order's pace in
## the state. 2: a unit carries a movement order and a combat order at once
## (state fields 5..8), plus aim target and torso twist, hold fire; order
## kind cease_fire.
const PROTOCOL := 4
## No packet from the host is bigger than this.
const MAX_PACKET := 65536
## No packet from the joiner is bigger than this (orders are small).
const MAX_JOINER_PACKET := 1024
## A peer that has not been let in yet may send only this much per packet.
const MAX_HELLO_PACKET := 512
## Battle clock bounds a state or events packet may carry.
const MAX_TIME := 3600.0
const MAX_STEP := 108000
## Host sends battle state this many times a second.
const STATE_RATE := 10
const MAX_UNITS := 16
const MAX_MOUNTS := 32
const MAX_SHOTS := 512
const MAX_EVENTS := 512
const MAX_ORDER_UNITS := 8
const MAX_TEXT := 64
const TOKEN_LENGTH := 32
const NONCE_LENGTH := 32

## A unit holds a movement and a combat order at once; each kind touches one
## of them only: move and stop the movement order, attack and cease_fire the
## combat order.
const ORDER_KINDS: Array[String] = ["move", "attack", "stop", "cease_fire"]
const SESSION_STATES: Array[String] = ["lobby", "running", "countdown", "paused", "dropped", "over"]
## Folders whose files make up the game a peer runs: battle rules, wire
## format, battle glue and data. A difference in any of them refuses a join.
const CODE_FOLDERS: Array[String] = ["res://sim", "res://net", "res://game", "res://data"]
const RESULT_REASONS: Array[String] = ["side destroyed", "both sides destroyed", "no working weapons left",
	"time limit", "side two disconnected"]

## Events passed on to the joiner's display, and the fields each keeps, with
## their types. Every other event or field stays on the host.
const EVENT_FIELDS := {
	"weapon_fired": {"unit": TYPE_INT, "mount": TYPE_INT, "weapon": TYPE_STRING, "location": TYPE_STRING,
		"target": TYPE_INT, "shots": TYPE_INT, "distance": TYPE_FLOAT, "chance": TYPE_FLOAT,
		"travel_time": TYPE_FLOAT, "twist": TYPE_FLOAT},
	"shot_landed": {"unit": TYPE_INT, "target": TYPE_INT, "mount": TYPE_INT, "weapon": TYPE_STRING,
		"flight_time": TYPE_FLOAT, "damage": TYPE_FLOAT},
	"shot_missed": {"unit": TYPE_INT, "target": TYPE_INT, "mount": TYPE_INT, "weapon": TYPE_STRING,
		"flight_time": TYPE_FLOAT, "reason": TYPE_STRING},
	"hit": {"unit": TYPE_INT, "location": TYPE_STRING, "aimed": TYPE_STRING, "arc": TYPE_STRING,
		"source": TYPE_INT, "damage": TYPE_FLOAT},
	"part_destroyed": {"unit": TYPE_INT, "location": TYPE_STRING},
	"unit_destroyed": {"unit": TYPE_INT, "cause": TYPE_STRING},
	"unit_immobilized": {"unit": TYPE_INT},
}

## Per unit in a state packet: one flat array, in this order.
##   0 x, 1 z, 2 height, 3 heading, 4 speed,
##   5 movement order (SimUnit.Move), 6 move_x, 7 move_z,
##   8 combat order target (-1 none), 9 destroyed (0/1),
##   10 destroyed-parts bit mask, 11 heat, 12 overheated (0/1), 13 heat_level,
##   14..19 armour (six locations), 20..25 structure,
##   26 aim target (-1 none), 27 torso twist (radians, at most
##   Battle.TORSO_TWIST_LIMIT either way), 28 hold fire (0/1),
##   29 movement pace (SimUnit.Pace; own when not walking an order),
##   30 single-unit walk order (0/1),
##   31.. reload per mount
## Both orders ride in every state, so the joiner always shows what the host
## has: a unit walking its path with a target keeps both.
const UNIT_FIXED := 31
## One bit per unit per side in the state packet's "spotted" list: bit
## (16 * (side - 1) + unit id), so a side's set of enemy ids rides in one
## int. MAX_UNITS caps ids below 16.
const SPOT_BITS := 32


# --- packing -----------------------------------------------------------

static func pack(msg: Dictionary) -> PackedByteArray:
	return NetCodec.encode(msg)


## The Dictionary in `bytes`, or {} if it is bigger than `max_size`, not
## well formed, not a Dictionary, or has no text "t".
static func unpack(bytes: PackedByteArray, max_size: int = MAX_PACKET) -> Dictionary:
	if bytes.size() == 0 or bytes.size() > max_size:
		return {}
	var r := NetCodec.decode(bytes)
	if not r[0] or not r[1] is Dictionary:
		return {}
	var d: Dictionary = r[1]
	if not d.get("t") is String or d.size() > 16:
		return {}
	return d


# --- identity ----------------------------------------------------------

## Game version: protocol, engine and the project's version setting
## (application/config/version, which the release tag must match).
static func game_version() -> String:
	return "p%d/%s/%s" % [PROTOCOL, Engine.get_version_info().string,
		str(ProjectSettings.get_setting("application/config/version", ""))]


## SHA-256 of every unit and weapon data file (paths and bytes), in sorted
## order: two players with any difference in the data get different hashes.
static func data_hash(data_dir: String = "res://data") -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for folder in ["units", "weapons"]:
		var dir := DirAccess.open(data_dir.path_join(folder))
		if dir == null:
			ctx.update(("missing:" + folder).to_utf8_buffer())
			continue
		var names: Array = Array(dir.get_files())
		names.sort()
		for n in names:
			if not String(n).ends_with(".json"):
				continue
			var path := data_dir.path_join(folder).path_join(n)
			ctx.update((folder + "/" + String(n) + "\n").to_utf8_buffer())
			ctx.update(FileAccess.get_file_as_bytes(path))
	return ctx.finish().hex_encode()


## SHA-256 of every file under `folders` (recursively, sorted, paths and
## bytes; .uid and .import files left out). Two builds that differ in battle
## rules, wire format or glue get different hashes. An exported build holds
## its scripts in another form than the editor, so an export and an editor
## run of the same commit also differ.
static func code_hash(folders: Array[String] = CODE_FOLDERS) -> String:
	var files: Array[String] = []
	for f in folders:
		_list_files(f, files, 0)
	files.sort()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for path in files:
		ctx.update((path + "\n").to_utf8_buffer())
		ctx.update(FileAccess.get_file_as_bytes(path))
	return ctx.finish().hex_encode()


static func _list_files(dir_path: String, out: Array[String], depth: int) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null or depth > 6:
		return
	for n in dir.get_files():
		if n.ends_with(".uid") or n.ends_with(".import"):
			continue
		out.append(dir_path.path_join(n))
	for d in dir.get_directories():
		_list_files(dir_path.path_join(d), out, depth + 1)


static func new_token() -> String:
	return Crypto.new().generate_random_bytes(TOKEN_LENGTH / 2).hex_encode()


static func new_nonce() -> String:
	return Crypto.new().generate_random_bytes(NONCE_LENGTH / 2).hex_encode()


static func is_token(v: Variant) -> bool:
	return _is_hex(v, TOKEN_LENGTH)


static func is_nonce(v: Variant) -> bool:
	return _is_hex(v, NONCE_LENGTH)


static func _is_hex(v: Variant, length: int) -> bool:
	if not v is String or (v as String).length() != length:
		return false
	return (v as String).is_valid_hex_number(false)


## HMAC-SHA256 with the session token as key, hex. `role` is "host" or
## "join" so one side's proof is never valid as the other's.
static func proof(token: String, role: String, first_nonce: String, second_nonce: String) -> String:
	var msg := ("%s|%s|%s" % [role, first_nonce, second_nonce]).to_ascii_buffer()
	return Crypto.new().hmac_digest(HashingContext.HASH_SHA256, token.to_ascii_buffer(), msg).hex_encode()


## The host's proof for the joiner: it holds the token.
static func host_proof(token: String, cnonce: String, hnonce: String) -> String:
	return proof(token, "host", cnonce, hnonce)


## The joiner's proof for the host: it holds the token.
static func join_proof(token: String, cnonce: String, hnonce: String) -> String:
	return proof(token, "join", hnonce, cnonce)


## True if `got` equals `want` (both hex text), compared in constant time.
static func proof_matches(got: Variant, want: String) -> bool:
	if not _is_hex(got, want.length()):
		return false
	return Crypto.new().constant_time_compare((got as String).to_ascii_buffer(), want.to_ascii_buffer())


## A short string safe to show: only printable ASCII, at most MAX_TEXT long.
static func clean_text(v: Variant) -> String:
	if not v is String:
		return ""
	var s: String = (v as String).left(MAX_TEXT)
	var out := ""
	for i in s.length():
		var c := s.unicode_at(i)
		if c >= 32 and c < 127:
			out += char(c)
	return out


# --- hello -------------------------------------------------------------

## `rejoin`: asking for a seat back (proved with the token after a
## challenge); otherwise a new player in the lobby.
static func hello(rejoin: bool, cnonce: String) -> Dictionary:
	return {"t": "hello", "version": game_version(), "data": data_hash(), "code": code_hash(),
		"rejoin": rejoin, "nonce": cnonce}


## Why the host refuses hello `msg` ("" means go on).
static func hello_error(msg: Dictionary, version: String, data: String, code: String) -> String:
	if msg.get("t") != "hello":
		return "bad hello"
	if msg.get("version") != version:
		return "different game version (host %s)" % version
	if msg.get("data") != data:
		return "different data files"
	if msg.get("code") != code:
		return "different game build"
	if not msg.get("rejoin") is bool or not is_nonce(msg.get("nonce")):
		return "bad hello"
	return ""


# --- orders ------------------------------------------------------------

static func order_move(unit_ids: Array, point: Vector3, pace: int = SimUnit.Pace.OWN) -> Dictionary:
	return {"t": "order", "kind": "move", "units": unit_ids.duplicate(), "x": point.x, "z": point.z,
		"pace": pace}


static func order_attack(unit_ids: Array, target_id: int) -> Dictionary:
	return {"t": "order", "kind": "attack", "units": unit_ids.duplicate(), "target": target_id}


static func order_stop(unit_ids: Array) -> Dictionary:
	return {"t": "order", "kind": "stop", "units": unit_ids.duplicate()}


static func order_cease_fire(unit_ids: Array) -> Dictionary:
	return {"t": "order", "kind": "cease_fire", "units": unit_ids.duplicate()}


## The order in `msg` reduced to the units `side` owns and may command, as
## {kind, units: Array[int], point: Vector3, target: int, pace: int}, or {} if
## nothing in it is valid. Units of the other side, dead units, unknown ids,
## duplicates and non-numbers are dropped; a bad point, target or pace drops
## all.
static func validate_order(msg: Dictionary, battle: Battle, side: int) -> Dictionary:
	if msg.get("t") != "order" or battle == null:
		return {}
	var kind: Variant = msg.get("kind")
	if not kind is String or kind not in ORDER_KINDS:
		return {}
	var raw: Variant = msg.get("units")
	if not raw is Array or (raw as Array).size() == 0 or (raw as Array).size() > MAX_ORDER_UNITS:
		return {}
	var ids: Array[int] = []
	for v in raw:
		if not v is int:
			continue
		var u := battle.get_unit(v)
		if u != null and u.side == side and not u.destroyed and v not in ids:
			ids.append(v)
	if ids.is_empty():
		return {}
	var out := {"kind": kind, "units": ids, "point": Vector3.ZERO, "target": -1, "pace": SimUnit.Pace.OWN}
	match kind:
		"move":
			var x: Variant = msg.get("x")
			var z: Variant = msg.get("z")
			if not _finite(x) or not _finite(z) or absf(float(x)) > 1.0e5 or absf(float(z)) > 1.0e5:
				return {}
			out.point = Vector3(float(x), 0.0, float(z))
			var pace: Variant = msg.get("pace")
			if not pace is int or pace < 0 or pace >= SimUnit.Pace.size():
				return {}
			out.pace = pace
		"attack":
			var t: Variant = msg.get("target")
			if not t is int:
				return {}
			var target := battle.get_unit(t)
			if target == null or target.side == side or target.destroyed:
				return {}
			out.target = t
	return out


## Give a validated order (from validate_order) to the battle through `sink`.
## Each kind does exactly one thing on the host, whatever the battle state:
## move / stop set / clear the movement order, attack / cease_fire the target.
static func apply_order(order: Dictionary, sink: CommandSink) -> void:
	match String(order.get("kind", "")):
		"move":
			sink.move(order.units, order.point, int(order.get("pace", SimUnit.Pace.OWN)))
		"attack":
			sink.attack(order.units, order.target)
		"stop":
			sink.stop(order.units)
		"cease_fire":
			sink.cease_fire(order.units)


# --- state -------------------------------------------------------------

static func encode_state(battle: Battle) -> Dictionary:
	var units: Array = []
	for u in battle.units:
		var mask := 0
		for i in SimUnit.LOCATIONS.size():
			if u.is_part_destroyed(SimUnit.LOCATIONS[i]):
				mask |= 1 << i
		var a := PackedFloat64Array([u.position.x, u.position.y, u.height, u.heading, u.speed,
			u.move_order, u.move_point.x, u.move_point.y, u.order_target, 1 if u.destroyed else 0, mask,
			u.heat(), 1 if u.is_overheated() else 0, u.heat_level])
		for loc in SimUnit.LOCATIONS:
			a.append(u.armour[loc])
		for loc in SimUnit.LOCATIONS:
			a.append(u.structure[loc])
		a.append(u.aim_target)
		a.append(u.torso_twist)
		a.append(1 if u.hold_fire else 0)
		a.append(u.move_pace)
		a.append(1 if u.move_single else 0)
		var reloads: Array = u.weapon_state.get("_reloads")
		for i in u.weapons.size():
			a.append(float(reloads[i]) if reloads != null and i < reloads.size() else 0.0)
		units.append(a)
	var shots := PackedFloat64Array()
	for s in battle.shots:
		if shots.size() >= MAX_SHOTS * 6:
			break
		shots.append_array([s.unit, s.target, s.mount, s.fired_at, s.land_at, 1 if s.hit else 0])
	# The spotted sets ride as two ints, one bit per enemy unit id: bit
	# (16 * (side - 1) + unit id). A side's set is only ever enemy ids.
	var spot1 := 0
	var spot2 := 0
	for id in battle.spotted.get(1, []):
		if id is int and id >= 0 and id < 16:
			spot1 |= 1 << id
	for id in battle.spotted.get(2, []):
		if id is int and id >= 0 and id < 16:
			spot2 |= 1 << id
	return {"t": "state", "step": battle.step_count, "time": battle.elapsed, "units": units,
		"shots": shots, "spot1": float(spot1), "spot2": float(spot2)}


## Check state packet `msg` against `battle` (the joiner's copy, built from
## the same data) and, if every field is sound, write it in. Returns "" on
## success or what was wrong; on any error nothing is written.
static func apply_state(msg: Dictionary, battle: Battle) -> String:
	if msg.get("t") != "state":
		return "not a state packet"
	var step: Variant = msg.get("step")
	var time: Variant = msg.get("time")
	if not step is int or step < 0 or step > MAX_STEP or not _finite(time) or time < 0.0 or time > MAX_TIME:
		return "bad step or time"
	var units: Variant = msg.get("units")
	if not units is Array or (units as Array).size() != battle.units.size() or battle.units.size() > MAX_UNITS:
		return "unit count"
	var shots: Variant = msg.get("shots")
	if not shots is PackedFloat64Array or (shots as PackedFloat64Array).size() % 6 != 0 \
			or (shots as PackedFloat64Array).size() > MAX_SHOTS * 6:
		return "bad shots"
	var spot1: Variant = msg.get("spot1")
	var spot2: Variant = msg.get("spot2")
	if not _finite(spot1) or not _finite(spot2) or float(spot1) < 0.0 or float(spot1) >= float(1 << 16) \
			or float(spot2) < 0.0 or float(spot2) >= float(1 << 16) \
			or float(spot1) != floorf(float(spot1)) or float(spot2) != floorf(float(spot2)):
		return "bad spotted sets"
	# Check everything before changing anything.
	for i in battle.units.size():
		var err := _unit_error(units[i], battle.units[i], battle.units.size())
		if err != "":
			return "unit %d: %s" % [i, err]
	var new_shots: Array[Dictionary] = []
	var sa: PackedFloat64Array = shots
	for k in range(0, sa.size(), 6):
		var s := _shot_from(sa, k, battle)
		if s.is_empty():
			return "bad shot"
		new_shots.append(s)
	for i in battle.units.size():
		_write_unit(units[i], battle.units[i])
	battle.step_count = step
	battle.elapsed = time
	battle.shots = new_shots
	# The joiner never runs the spotting pass: its visibility comes from the
	# host's sets, which carry only this battle's unit ids (already checked).
	battle.spotted = {1: _spot_ids(int(spot1), battle), 2: _spot_ids(int(spot2), battle)}
	return ""


## The unit ids set in a spotted-set integer, filtered to this battle's own
## units (a host packet can only carry ids it has, and the range was checked).
static func _spot_ids(bits: int, battle: Battle) -> Array:
	var out: Array = []
	for i in battle.units.size():
		if bits & (1 << i):
			out.append(i)
	return out


static func _unit_error(v: Variant, u: SimUnit, unit_count: int) -> String:
	if not v is PackedFloat64Array:
		return "not a number list"
	var a: PackedFloat64Array = v
	if a.size() != UNIT_FIXED + u.weapons.size():
		return "length"
	for x in a:
		if not is_finite(x):
			return "not finite"
	if absf(a[0]) > 1.0e5 or absf(a[1]) > 1.0e5 or absf(a[2]) > 1.0e4 or absf(a[6]) > 1.0e5 or absf(a[7]) > 1.0e5:
		return "position out of range"
	if absf(a[3]) > TAU or a[4] < 0.0 or a[4] > 1000.0:
		return "heading or speed"
	if a[5] not in [float(SimUnit.Move.NONE), float(SimUnit.Move.GOTO), float(SimUnit.Move.PURSUE)] \
			or a[8] != floorf(a[8]) or a[8] < -1.0 or a[8] >= unit_count:
		return "order"
	if a[5] == float(SimUnit.Move.PURSUE) and a[8] < 0.0:
		return "order"
	if a[26] != floorf(a[26]) or a[26] < -1.0 or a[26] >= unit_count:
		return "aim"
	if absf(a[27]) > Battle.TORSO_TWIST_LIMIT + 1e-6:
		return "aim"
	if a[28] not in [0.0, 1.0]:
		return "flags"
	if a[29] != floorf(a[29]) or a[29] < 0.0 or a[29] >= float(SimUnit.Pace.size()):
		return "pace"
	if a[5] != float(SimUnit.Move.GOTO):
		if a[29] != 0.0 or a[30] != 0.0:
			return "pace"
	if a[30] not in [0.0, 1.0]:
		return "flags"
	if a[9] not in [0.0, 1.0] or a[12] not in [0.0, 1.0] or a[10] != floorf(a[10]) or a[10] < 0.0 or a[10] > 63.0:
		return "flags"
	if a[11] < 0.0 or a[11] > 1.0e6 or a[13] not in [0.0, 1.0, 2.0, 3.0]:
		return "heat"
	for i in SimUnit.LOCATIONS.size():
		var loc := SimUnit.LOCATIONS[i]
		if a[14 + i] < 0.0 or a[14 + i] > u.max_armour[loc] + 1e-6:
			return "armour"
		if a[20 + i] < 0.0 or a[20 + i] > u.max_structure[loc] + 1e-6:
			return "structure"
	for i in u.weapons.size():
		if a[UNIT_FIXED + i] < 0.0 or a[UNIT_FIXED + i] > 1.0e4:
			return "reload"
	return ""


static func _write_unit(a: PackedFloat64Array, u: SimUnit) -> void:
	u.position = Vector2(a[0], a[1])
	u.height = a[2]
	u.heading = wrapf(a[3], -PI, PI)
	u.speed = a[4]
	u.move_order = int(a[5])
	u.move_point = Vector2(a[6], a[7])
	u.order_target = int(a[8])
	u.aim_target = int(a[26])
	u.torso_twist = a[27]
	u.hold_fire = a[28] != 0.0
	u.move_pace = int(a[29])
	u.move_single = a[30] != 0.0
	u.destroyed = a[9] != 0.0
	var mask := int(a[10])
	u.destroyed_parts.clear()
	for i in SimUnit.LOCATIONS.size():
		if mask & (1 << i):
			u.destroyed_parts[SimUnit.LOCATIONS[i]] = true
	u.heat_level = int(a[13])
	for i in SimUnit.LOCATIONS.size():
		u.armour[SimUnit.LOCATIONS[i]] = a[14 + i]
		u.structure[SimUnit.LOCATIONS[i]] = a[20 + i]
	# The joiner's copy never steps, so its weapon state is only a display
	# store: write the host's numbers straight in.
	var ws: RefCounted = u.weapon_state
	ws.set("_heat", a[11])
	ws.set("_overheated", a[12] != 0.0)
	var reloads: Array[float] = []
	for i in u.weapons.size():
		reloads.append(a[UNIT_FIXED + i])
	ws.set("_reloads", reloads)


static func _shot_from(a: PackedFloat64Array, k: int, battle: Battle) -> Dictionary:
	for j in 6:
		if not is_finite(a[k + j]):
			return {}
	var shooter := battle.get_unit(int(a[k])) if a[k] == floorf(a[k]) else null
	var target := battle.get_unit(int(a[k + 1])) if a[k + 1] == floorf(a[k + 1]) else null
	var mount := int(a[k + 2])
	if shooter == null or target == null or a[k + 2] != floorf(a[k + 2]) or mount < 0 or mount >= shooter.weapons.size():
		return {}
	if a[k + 3] < 0.0 or a[k + 4] < a[k + 3] or a[k + 4] > 1.0e6 or a[k + 5] not in [0.0, 1.0]:
		return {}
	return {"unit": shooter.id, "target": target.id, "mount": mount,
		"weapon": String(shooter.weapons[mount].weapon_id), "damage": 0.0, "from": shooter.position,
		"fired_at": a[k + 3], "land_at": a[k + 4], "hit": a[k + 5] != 0.0}


# --- events ------------------------------------------------------------

## The step's events the joiner's display needs, with only the fields it
## reads, plus the battle clock and the shots fired this step (so the
## display can tell hits from misses as the projectiles leave).
static func encode_events(battle: Battle, events: Array[Dictionary]) -> Dictionary:
	var out: Array = []
	for e in events:
		var fields: Dictionary = EVENT_FIELDS.get(e.get("type"), {})
		if fields.is_empty():
			continue
		var c := {"type": e.type}
		for k in fields:
			if e.has(k):
				c[k] = e[k]
		out.append(c)
		if out.size() >= MAX_EVENTS:
			break
	var fresh := PackedFloat64Array()
	for s in battle.shots:
		if absf(float(s.fired_at) - battle.elapsed) < 1e-6 and fresh.size() < MAX_SHOTS * 6:
			fresh.append_array([s.unit, s.target, s.mount, s.fired_at, s.land_at, 1 if s.hit else 0])
	return {"t": "events", "step": battle.step_count, "time": battle.elapsed, "events": out, "shots": fresh}


## Checked copy of events packet `msg` for `battle`:
## {step, time, events: Array[Dictionary], shots: Array[Dictionary]}, or {}.
static func decode_events(msg: Dictionary, battle: Battle) -> Dictionary:
	if msg.get("t") != "events":
		return {}
	var step: Variant = msg.get("step")
	var time: Variant = msg.get("time")
	var raw: Variant = msg.get("events")
	var shots: Variant = msg.get("shots")
	if not step is int or step < 0 or step > MAX_STEP or not _finite(time) or time < 0.0 or time > MAX_TIME:
		return {}
	if not raw is Array or (raw as Array).size() > MAX_EVENTS:
		return {}
	if not shots is PackedFloat64Array or (shots as PackedFloat64Array).size() % 6 != 0 \
			or (shots as PackedFloat64Array).size() > MAX_SHOTS * 6:
		return {}
	var events: Array[Dictionary] = []
	for v in raw:
		var e := _event(v, battle)
		if e.is_empty():
			return {}
		e["step"] = step
		events.append(e)
	var new_shots: Array[Dictionary] = []
	for k in range(0, (shots as PackedFloat64Array).size(), 6):
		var s := _shot_from(shots, k, battle)
		if s.is_empty():
			return {}
		new_shots.append(s)
	return {"step": step, "time": float(time), "events": events, "shots": new_shots}


static func _event(v: Variant, battle: Battle) -> Dictionary:
	if not v is Dictionary:
		return {}
	var d: Dictionary = v
	var type: Variant = d.get("type")
	if not type is String or not EVENT_FIELDS.has(type) or d.size() > EVENT_FIELDS[type].size() + 1:
		return {}
	var fields: Dictionary = EVENT_FIELDS[type]
	var out := {"type": type}
	for k in fields:
		var x: Variant = d.get(k)
		match fields[k]:
			TYPE_INT:
				if not x is int:
					return {}
			TYPE_FLOAT:
				if not _finite(x):
					return {}
				x = float(x)
			TYPE_STRING:
				if not x is String or (x as String).length() > MAX_TEXT:
					return {}
		out[k] = x
	# Every unit, mount, location and weapon named must exist.
	for k in ["unit", "target"]:
		if out.has(k) and battle.get_unit(out[k]) == null:
			return {}
	if out.has("source") and out.source != -1 and battle.get_unit(out.source) == null:
		return {}
	if out.has("mount"):
		var u := battle.get_unit(out.unit)
		if out.mount < 0 or out.mount >= u.weapons.size():
			return {}
		if out.has("weapon") and out.weapon != String(u.weapons[out.mount].weapon_id):
			return {}
	for k in ["location", "aimed"]:
		if out.has(k) and out[k] not in SimUnit.LOCATIONS:
			return {}
	if out.has("shots") and (out.shots < 0 or out.shots > 64):
		return {}
	if out.has("travel_time") and (out.travel_time < 0.0 or out.travel_time > 600.0):
		return {}
	if out.has("flight_time") and (out.flight_time < 0.0 or out.flight_time > 600.0):
		return {}
	if out.has("distance") and (out.distance < 0.0 or out.distance > 1.0e5):
		return {}
	if out.has("chance") and (out.chance < 0.0 or out.chance > 1.0):
		return {}
	if out.has("twist") and absf(out.twist) > Battle.TORSO_TWIST_LIMIT + 1e-6:
		return {}
	if out.has("damage") and (out.damage < 0.0 or out.damage > 1.0e4):
		return {}
	return out


# --- result and session ------------------------------------------------

static func encode_result(result: Dictionary) -> Dictionary:
	return {"t": "result", "winner": int(result.get("winner", 0)), "reason": String(result.get("reason", "")),
		"time": float(result.get("time", 0.0))}


## {winner, reason, time} from result packet `msg`, or {}. An unknown reason
## reads "unknown"; survivors are left for the joiner to work out itself.
static func decode_result(msg: Dictionary) -> Dictionary:
	if msg.get("t") != "result":
		return {}
	var w: Variant = msg.get("winner")
	var time: Variant = msg.get("time")
	if not w is int or w < 0 or w > 2 or not _finite(time) or time < 0.0 or time > MAX_TIME:
		return {}
	var reason: Variant = msg.get("reason")
	return {"winner": w, "reason": reason if reason is String and reason in RESULT_REASONS else "unknown",
		"time": float(time)}


static func encode_session(status: Dictionary) -> Dictionary:
	return {"t": "session", "state": String(status.state), "by": int(status.by), "left": float(status.left)}


## {state, by, left} from session packet `msg`, or {}.
static func decode_session(msg: Dictionary) -> Dictionary:
	if msg.get("t") != "session":
		return {}
	var state: Variant = msg.get("state")
	var by: Variant = msg.get("by")
	var left: Variant = msg.get("left")
	if not state is String or state not in SESSION_STATES or not by is int or by < 0 or by > 2:
		return {}
	if not _finite(left) or left < 0.0 or left > 3600.0:
		return {}
	# Only combinations the host can be in: who paused, who dropped.
	match String(state):
		"paused":
			if by == 0:
				return {}
		"dropped":
			if by != 2:
				return {}
		_:
			if by != 0:
				return {}
	return {"state": state, "by": by, "left": float(left)}


static func _finite(v: Variant) -> bool:
	return (v is float or v is int) and is_finite(float(v))
