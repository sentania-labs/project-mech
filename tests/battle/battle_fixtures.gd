extends RefCounted
## Real data for the battle tests, loaded once.

const DataLoader = preload("res://data/loader.gd")

static var _data: Dictionary = {}

static func data() -> Dictionary:
	if _data.is_empty():
		_data = DataLoader.load_all()
	return _data

static func unit(id: String) -> Dictionary:
	return data().units[id]

static func battle(seed_value: int = 1) -> Battle:
	return Battle.new(seed_value, data().weapons)

## A copy of a real unit with no weapons and armour no test will get through.
static func dummy(base_id: String = "assault_01") -> Dictionary:
	var d: Dictionary = unit(base_id).duplicate(true)
	d.id = "dummy"
	d.weapon_mounts = []
	for loc in d.locations:
		d.locations[loc].armour = 1.0e6
	return d

static func of_type(events: Array, type: String, unit_id: int = -1) -> Array:
	return events.filter(func(e): return e.type == type and (unit_id < 0 or e.unit == unit_id))

## Step `b` for `seconds`, returning every event.
static func run(b: Battle, seconds: float) -> Array:
	var all: Array = []
	for i in int(round(seconds * Battle.STEPS_PER_SECOND)):
		b.step()
		all.append_array(b.take_events())
	return all
