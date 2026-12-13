extends Node3D

@onready var _views: Array[Camera3D] = [$Overview, $Hill, $Shoreline]


func _ready() -> void:
	if RenderingServer.get_current_rendering_method() != "gl_compatibility":
		get_viewport().screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	$Overview.look_at(Vector3(0, 21, -8))
	$Hill.look_at(Vector3(-240, 56, -62))
	$Shoreline.look_at(Vector3(151, 1, 139))
	match OS.get_environment("TERRAIN_DEMO_VIEW"):
		"hill": $Hill.make_current()
		"shoreline": $Shoreline.make_current()
		_: $Overview.make_current()


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode >= KEY_1 and event.keycode <= KEY_3:
			_views[event.keycode - KEY_1].make_current()
