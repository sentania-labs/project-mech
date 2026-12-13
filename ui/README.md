# Command Screen (`ui/`)

Real-time squad command screen with an overhead 3D camera rig, unit selection, order dispatch, and bottom squad command bar.

## Interfaces for Battle Integration

- `ui/command_sink.gd` (`CommandSink`): outgoing player order sink.
  - `move(unit_ids: Array, point: Vector3) -> void` (`point.x` and `point.z` are ground plane coordinates)
  - `attack(unit_ids: Array, target_id) -> void`
  - `stop(unit_ids: Array) -> void`
- `ui/unit_view.gd` (`UnitView`): read-only unit state adapter read by `CommandScreen` and `CommandBar`.
  - `get_squad_ids() -> Array`, `get_all_unit_ids() -> Array`, `has_unit(unit_id) -> bool`
  - `get_unit_name(unit_id) -> String`, `get_unit_class(unit_id) -> String`
  - `is_friendly(unit_id) -> bool`, `is_destroyed(unit_id) -> bool`
  - `get_unit_position(unit_id) -> Vector3`, `get_unit_heading(unit_id) -> float`, `get_unit_height(unit_id) -> float`
  - `get_location_condition(unit_id, location: String) -> UnitView.LocationCondition` (see `UnitView.condition_from_points(...)`)
  - `get_heat_fraction(unit_id) -> float`, `is_overheated(unit_id) -> bool`
  - `get_weapons(unit_id) -> Array[Dictionary]` (`{"name": String, "status": UnitView.WeaponStatus, "location": String}`)

## Demo and Fakes

- `scenes/command_demo.tscn` (`ui/command_demo.gd`): flat ground + 4 squad and 2 enemy placeholder scaffolding markers driven by `FakeUnitView` (`ui/fake_unit_view.gd`) and `FakeCommandSink` (`ui/fake_command_sink.gd`).
- Capture at 720p and 1080p:
  - `tools/capture.sh scenes/command_demo.tscn /mnt/holding/project-mech/captures/ui/command_demo_1280x720.png`
  - `CAPTURE_RESOLUTION=1920x1080 tools/capture.sh scenes/command_demo.tscn /mnt/holding/project-mech/captures/ui/command_demo_1920x1080.png`
