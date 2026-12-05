extends SceneTree

## Room-lighting smoke test: light_type serialization round-trip,
## FloorManager.set_room_light_type, and the per-room deemphasis
## material's lighting uniforms (sky grade / mood tint / lamp pools)
## for each LightType.

var _failures: Array[String] = []
var _frames := 0
var _world: RoomWorld
var _floor_manager: FloorManager
var _room: Room

const GRID_PATH := "res://Resources/IsometricGrid/TestGrid.tres"
const ROOM_SCENE := "res://Scenes/World/Room.tscn"
const FURNITURE_CATALOG_PATH := "res://Resources/FurnitureCatalog.tres"

func _initialize() -> void:
	FloorSaveSystem.save_root = "user://smoke_room_lighting"
	var grid := load(GRID_PATH) as IsometricGrid
	_world = RoomWorld.new()
	_world.name = "RoomWorld"
	_world.grid = grid
	root.add_child(_world)

	# FloorManager must be inside the tree BEFORE the room registers
	# so RoomVisuals._floor_mgr() finds it via the floor_managers
	# group when apply_emphasis runs.
	_floor_manager = FloorManager.new()
	_floor_manager.name = "FloorManager"
	root.add_child(_floor_manager)

	_room = (load(ROOM_SCENE) as PackedScene).instantiate() as Room
	_room.grid = grid
	_room.size = Vector2i(8, 8)
	_world.register_room_at(_room, Vector2i(0, 0), Vector2i(0, 0))

	var spec := FloorRoomSpec.new()
	spec.room_id = Vector2i(0, 0)
	spec.global_origin = Vector2i(0, 0)
	spec.size = Vector2i(8, 8)
	spec.light_type = FloorRoomSpec.LightType.DARK
	var floor := Floor.new()
	floor.floor_id = &"test_floor"
	floor.rooms = [spec]
	_floor_manager.active_floor = floor

func _process(_delta: float) -> bool:
	_frames += 1
	if _frames < 8:
		return false
	_run_checks()
	_report()
	quit()
	return true

func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)

func _spec() -> FloorRoomSpec:
	return _floor_manager.active_floor.find_room_spec(Vector2i(0, 0))

func _material() -> ShaderMaterial:
	return _room.deemphasis_material as ShaderMaterial

func _set_light_and_refresh(light_type: int) -> void:
	_spec().light_type = light_type
	_world.visuals.refresh()

func _run_checks() -> void:
	var spec := _spec()
	_expect(spec != null, "floor has no room spec at (0,0)")
	if spec == null:
		return
	# Serialization round-trip keeps the lighting class.
	var entry := FloorSaveSystem.spec_to_layout_entry(spec)
	_expect(int(entry.get("light_type", -1)) == FloorRoomSpec.LightType.DARK,
		"layout entry light_type should be DARK (3), got %s" % entry.get("light_type"))
	var parsed := FloorManager.spec_from_layout_entry(entry)
	_expect(parsed != null and parsed.light_type == FloorRoomSpec.LightType.DARK,
		"spec_from_layout_entry lost light_type")
	# Missing key (older layout.json) defaults to outdoor.
	var legacy := FloorManager.spec_from_layout_entry({"room_id": [0, 0]})
	_expect(legacy != null and legacy.light_type == FloorRoomSpec.LightType.OUTDOOR,
		"missing light_type should default to OUTDOOR")
	# Setter clamps + persists.
	_expect(_floor_manager.set_room_light_type(Vector2i(0, 0), 99),
		"set_room_light_type(99) should succeed")
	_expect(spec.light_type == 3, "set_room_light_type should clamp to 3, got %s" % spec.light_type)
	spec.light_type = FloorRoomSpec.LightType.DARK
	# Lamp in the dark room feeds the shader's pool uniforms.
	var catalog := load(FURNITURE_CATALOG_PATH) as FurnitureCatalog
	var lamp := catalog.get_definition(&"luxury_lamp")
	_expect(lamp != null, "luxury_lamp definition missing")
	if lamp != null and _room.block_layer != null:
		_room.block_layer.place_furniture(lamp, Vector2i(3, 3), 0.0, 0)
	# DARK: material exists, mood active, lamp pool registered.
	_set_light_and_refresh(FloorRoomSpec.LightType.DARK)
	var mat := _material()
	_expect(mat != null, "dark room has no deemphasis material")
	if mat != null:
		_expect(is_equal_approx(float(mat.get_shader_parameter(&"mood_active")), 1.0),
			"dark room mood_active should be 1")
		_expect(is_equal_approx(float(mat.get_shader_parameter(&"sky_grade")), 0.0),
			"dark room should not follow the sky grade")
		_expect(int(mat.get_shader_parameter(&"lamp_count")) == 1,
			"dark room lamp_count should be 1, got %s" % mat.get_shader_parameter(&"lamp_count"))
		var tint := mat.get_shader_parameter(&"mood_tint") as Color
		_expect(tint != null and tint.get_luminance() < 0.2,
			"dark room mood_tint should be near-black")
	# set_sky_grade pushes grade + camera uniforms onto materials.
	var top := Color(0.2, 0.2, 0.35)
	_world.visuals.set_sky_grade(top, Color(0.3, 0.3, 0.5), 720.0,
		Vector2(100, 200), 2.0)
	if mat != null:
		var pushed := mat.get_shader_parameter(&"grade_top") as Color
		_expect(pushed != null and pushed.is_equal_approx(top),
			"set_sky_grade should push grade_top to the material")
	# BUILDING: no material at all — always bright.
	_set_light_and_refresh(FloorRoomSpec.LightType.BUILDING)
	_expect(_material() == null,
		"building room should carry no material")
	# OUTDOOR: material with sky_grade on, mood off.
	_set_light_and_refresh(FloorRoomSpec.LightType.OUTDOOR)
	mat = _material()
	_expect(mat != null, "outdoor room should have a material for the sky grade")
	if mat != null:
		_expect(is_equal_approx(float(mat.get_shader_parameter(&"sky_grade")), 1.0),
			"outdoor room sky_grade should be 1")
		_expect(is_equal_approx(float(mat.get_shader_parameter(&"mood_active")), 0.0),
			"outdoor room mood_active should be 0")
	# Back to outdoor spec for cleanliness.
	spec.light_type = FloorRoomSpec.LightType.OUTDOOR

func _report() -> void:
	if _failures.is_empty():
		print("ROOM_LIGHTING_SMOKE: OK")
	else:
		for failure in _failures:
			printerr("ROOM_LIGHTING_SMOKE FAIL: " + failure)
		print("ROOM_LIGHTING_SMOKE: FAILED (%d)" % _failures.size())
