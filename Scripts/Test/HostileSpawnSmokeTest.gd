extends SceneTree

## Smoke test for hostile-room ENTRY-ONLY auto-encounter: the check
## runs once per room visit against the live enemies inside at that
## moment. Empty/peaceful entries evaluate immediately and the visit
## stays protected — mid-visit director spawns and post-battle spawns
## never aggro. Leaving and re-entering re-evaluates, and a floor
## switch clears the per-visit state cleanly. FloorManager +
## RoomWorld fixture (EnemyRosterSmokeTest style); saves redirect to
## a scratch root.

const GRID_PATH := "res://Resources/IsometricGrid/TestGrid.tres"
const TILE_CATALOG_PATH := "res://Resources/TileCatalog.tres"
const BLOCK_CATALOG_PATH := "res://Resources/BlockCatalog.tres"
const FURNITURE_CATALOG_PATH := "res://Resources/FurnitureCatalog.tres"
const CARPET_CATALOG_PATH := "res://Resources/CarpetCatalog.tres"
const BLOCK_SCENE_PATH := "res://Scenes/Objects/Block.tscn"
const PLAYER_SCENE_PATH := "res://Scenes/Player/Player.tscn"
const SCRATCH_ROOT := "user://smoke_hostile_spawn"

var _floor_manager: FloorManager
var _room_world: RoomWorld
var _player: Player
var _manager: CombatManager
var _frames := 0
var _failures: Array[String] = []

func _initialize() -> void:
	FloorSaveSystem.save_root = SCRATCH_ROOT
	_remove_dir_contents(SCRATCH_ROOT)
	_floor_manager = FloorManager.new()
	_floor_manager.name = "FloorManager"
	root.add_child(_floor_manager)
	_room_world = _make_room_world()
	_floor_manager.room_world = _room_world

func _setup() -> void:
	_spawn_player()
	_manager = CombatManager.new()
	_manager.name = "CombatManager"
	root.add_child(_manager)
	_manager.bind_player(_player)
	_run_checks()

func _make_room_world() -> RoomWorld:
	var world := RoomWorld.new()
	world.name = "ScratchRoomWorld"
	world.grid = load(GRID_PATH) as IsometricGrid
	world.room_dimensions = Vector2i(16, 16)
	world.default_tile_id = &"floor_iso"
	world.tile_catalog = load(TILE_CATALOG_PATH) as TileCatalog
	world.block_catalog = load(BLOCK_CATALOG_PATH) as BlockCatalog
	world.furniture_catalog = load(FURNITURE_CATALOG_PATH) as FurnitureCatalog
	world.carpet_catalog = load(CARPET_CATALOG_PATH) as CarpetCatalog
	world.block_scene = load(BLOCK_SCENE_PATH) as PackedScene
	world.player_scene = load(PLAYER_SCENE_PATH) as PackedScene
	world.hide_rooms_outside_neighborhood = false
	world.deemphasize_neighbors = false
	world.emphasis_transition_duration = 0.0
	world.room_slide_duration = 0.0
	root.add_child(world)
	return world

func _spawn_player() -> void:
	var scene := load(PLAYER_SCENE_PATH) as PackedScene
	_player = scene.instantiate() as Player
	_player.grid = _room_world.grid
	_player.move_duration = 0.0
	_room_world.entity_layer.add_child(_player)

func _spec(room_id: Vector2i, origin: Vector2i, size: Vector2i) -> FloorRoomSpec:
	var spec := FloorRoomSpec.new()
	spec.room_id = room_id
	spec.global_origin = origin
	spec.size = size
	return spec

func _remove_dir_contents(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for file_name in dir.get_files():
		dir.remove(file_name)
	for sub in dir.get_directories():
		_remove_dir_contents(path.path_join(sub))
		DirAccess.remove_absolute(path.path_join(sub))

func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)

func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 1:
		_setup()
	if _frames < 6:
		return false
	_report()
	quit()
	return true

func _report() -> void:
	if _failures.is_empty():
		print("HOSTILE_SPAWN_SMOKE: OK")
	else:
		print("HOSTILE_SPAWN_SMOKE: FAILED (%d)" % _failures.size())
		for failure in _failures:
			print("  FAIL: %s" % failure)

## Simulates walking into a room: assigns room/cell refs the way
## RoomWorld placement does, then runs one entry-evaluation frame.
func _enter(room: Room) -> void:
	_player.room = room
	_player.block_layer = room.block_layer
	_player.room_world = _room_world
	_player.room_size = room.size
	_player.place_at(Vector2i(4, 4), 0.0)
	_manager._update_hostile_trigger()

func _run_checks() -> void:
	_expect(_floor_manager != null and _room_world != null \
		and _player != null and _manager != null,
		"fixture refs missing")
	if _floor_manager == null or _manager == null:
		return

	# floor_a: two adjacent 8x8 rooms; floor_b: one room for the
	# switch test.
	var specs_a: Array[FloorRoomSpec] = [
		_spec(Vector2i(0, 0), Vector2i(0, 0), Vector2i(8, 8)),
		_spec(Vector2i(1, 0), Vector2i(8, 0), Vector2i(8, 8)),
	]
	var floor_a := _floor_manager.create_floor(&"floor_a", "Floor A", specs_a)
	var specs_b: Array[FloorRoomSpec] = [
		_spec(Vector2i(0, 0), Vector2i(0, 0), Vector2i(8, 8)),
	]
	var floor_b := _floor_manager.create_floor(&"floor_b", "Floor B", specs_b)
	_expect(floor_a != null and floor_b != null, "create_floor failed")
	if floor_a == null or floor_b == null:
		return
	_expect(_floor_manager.switch_floor(&"floor_a"), "switch to floor_a failed")
	var room_a := _room_world.get_room(Vector2i(0, 0))
	var room_b := _room_world.get_room(Vector2i(1, 0))
	_expect(room_a != null and room_b != null, "floor_a rooms missing")
	if room_a == null or room_b == null:
		return

	# --- (a) Empty hostile entry: no battle, and a mid-visit spawn
	# must NOT aggro for the rest of the visit. ---
	_expect(_floor_manager.set_room_hostile(Vector2i(0, 0), true),
		"set_room_hostile failed for room_a")
	_enter(room_a)
	_expect(_manager.session == null,
		"empty hostile room started a battle")
	var foe_a := _manager.spawn_enemy_at(room_a, Vector2i(2, 2))
	_expect(foe_a != null, "room_a slime spawn failed")
	_manager._update_hostile_trigger()
	_expect(_manager.session == null,
		"mid-visit spawn triggered a battle")

	# --- (b) Entry into a hostile room WITH live enemies: battle. ---
	_expect(_floor_manager.set_room_hostile(Vector2i(1, 0), true),
		"set_room_hostile failed for room_b")
	var foe_b := _manager.spawn_enemy_at(room_b, Vector2i(2, 2))
	_expect(foe_b != null, "room_b slime spawn failed")
	_enter(room_b)
	_expect(_manager.session != null \
			and _manager.session.state == CombatSession.State.ACTIVE,
		"entry into occupied hostile room did not start combat")

	# --- (c) Battle ends, player stays, new spawn: still protected. ---
	if _manager.session != null:
		_manager.session.end_encounter()
	_expect(_manager.session == null, "encounter did not end")
	var foe_b2 := _manager.spawn_enemy_at(room_b, Vector2i(3, 3))
	_expect(foe_b2 != null, "post-battle room_b spawn failed")
	_manager._update_hostile_trigger()
	_expect(_manager.session == null,
		"post-battle spawn re-aggroed without a re-entry")

	# --- (d) Leave and re-enter room_a (hostile, foe_a alive): the
	# entry evaluation runs again and the battle starts. ---
	_enter(room_a)
	_expect(_manager.session != null \
			and _manager.session.state == CombatSession.State.ACTIVE,
		"re-entry into hostile room with foes did not aggro")
	if _manager.session != null:
		_manager.session.end_encounter()

	# --- (e) Floor switch clears per-visit state; switching back and
	# re-entering evaluates fresh (roster restores foe_a). ---
	_expect(_floor_manager.switch_floor(&"floor_b"), "switch to floor_b failed")
	_expect(_manager._hostile_pending_room == null,
		"floor switch left hostile pending state")
	_expect(_floor_manager.switch_floor(&"floor_a"), "switch back to floor_a failed")
	var room_a_new := _room_world.get_room(Vector2i(0, 0))
	_expect(room_a_new != null, "room_a not rematerialized")
	if room_a_new == null:
		return
	_enter(room_a_new)
	_expect(_manager.session != null \
			and _manager.session.state == CombatSession.State.ACTIVE,
		"post-switch re-entry did not evaluate fresh")
	if _manager.session != null:
		_manager.session.end_encounter()
