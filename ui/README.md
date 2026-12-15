# Command Screen (`ui/`)

Real-time squad command screen with an overhead 3D camera rig, unit selection, order dispatch, and bottom squad command bar.

## Controls

- **Pan**: `WASD` / Arrow keys / Top, Left, Right screen edges (`S` is strictly pan back; edge scroll is suppressed over the bottom command bar and while box-dragging).
- **Rotate**: `Q` / `E` or Middle-mouse drag (`Shift` + Middle-drag tilts pitch).
- **Zoom**: Mouse wheel or `+` / `-` keys, toward the cursor, clamped between `min_zoom` and `max_zoom`; each tick multiplies the distance by `zoom_factor` so the zoom eases proportionally at any distance.
- **Select**: Left-click unit (`Shift`+click adds/toggles), drag selection box, number keys `1`-`4`, or click squad cards. Double-click a squad card to centre the camera on that unit.
- **Orders**: Right-click ground for `move`, right-click enemy for `attack`, `X` key or `HALT [X]` button for `stop`. A unit holds a move and a target at once: a move keeps the target (it fires on the way), an attack keeps the move. `X` halts (the target is kept); `X` again on the same selection, or `X` when no selected unit is moving on an order, sends cease fire instead. The bar says which was sent, and the battle does exactly that.

## Interfaces for Battle Integration

- `ui/command_sink.gd` (`CommandSink`): outgoing player order sink.
  - `move(unit_ids: Array, point: Vector3) -> void` (`point.x` and `point.z` are ground plane coordinates)
  - `attack(unit_ids: Array, target_id) -> void`
  - `stop(unit_ids: Array) -> void` (clears movement orders only, targets kept; moving units brake over subsequent simulation steps)
  - `cease_fire(unit_ids: Array) -> void` (clears targets only, movement orders kept)
- `ui/unit_view.gd` (`UnitView`): read-only unit state adapter read by `CommandScreen` and `CommandBar`.
  - `get_squad_ids() -> Array`, `get_all_unit_ids() -> Array`, `has_unit(unit_id) -> bool`
  - `get_unit_name(unit_id) -> String`, `get_unit_class(unit_id) -> String`
  - `is_friendly(unit_id) -> bool`, `is_destroyed(unit_id) -> bool`, `has_move_order(unit_id) -> bool` (X with none of the selection moving sends cease fire)
  - `get_unit_position(unit_id) -> Vector3`, `get_unit_heading(unit_id) -> float`, `get_unit_height(unit_id) -> float`
  - `has_ground_height() -> bool`, `get_ground_height(x: float, z: float) -> float` (optional; `CommandScreen.set_ground_provider(ground)` also accepts any `Ground` object with `height_at(x, z)`)
  - `get_location_condition(unit_id, location: String) -> UnitView.LocationCondition` (see `UnitView.condition_from_points(...)`)
  - `get_heat_fraction(unit_id) -> float`, `is_overheated(unit_id) -> bool`
  - `get_weapons(unit_id) -> Array[Dictionary]` (`{"name": String, "status": UnitView.WeaponStatus, "location": String}`; see `UnitView.weapon_status_from_state(...)` for `READY`, `RELOADING`, `HEAT_LOCKED`, `DISABLED`, `DESTROYED`)
- `CommandScreen.register_unit_visual(unit_id, node_3d)` binds a unit's rendered 3D mesh subtree for tight mesh-AABB mouse picking.

## Demo and Captures

- `scenes/command_demo.tscn` (`ui/command_demo.gd`): flat ground + 4 squad and 2 enemy placeholder scaffolding markers driven by `FakeUnitView` (`ui/fake_unit_view.gd`) and `FakeCommandSink` (`ui/fake_command_sink.gd`).
- Capture at 720p, 1080p, and with an overheated unit:
  - `tools/capture.sh scenes/command_demo.tscn /mnt/holding/project-mech/captures/ui/command_demo_1280x720.png`
  - `CAPTURE_RESOLUTION=1920x1080 tools/capture.sh scenes/command_demo.tscn /mnt/holding/project-mech/captures/ui/command_demo_1920x1080.png`
  - `DEMO_OVERHEAT=1 tools/capture.sh scenes/command_demo.tscn /mnt/holding/project-mech/captures/ui/command_demo_overheat_1280x720.png`
