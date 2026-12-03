extends SceneTree

## Smoke test for the in-memory live-enemy roster (CombatManager
## Phase 1): living enemies keep their identity/catalog/room/cell/
## facing across floor switches, defeated enemies stay dead, the
## spawn director treats enemy_spawns count as a max live
## population that refills after kills, restores never duplicate,
## and deleted floors/rooms
## prune their roster buckets. Single-player FloorManager + RoomWorld
## fixture (FloorManagementSmokeTest style) plus a bound
## CombatManager; all saves redirect to a scratch root.

const GRID_PATH := "res://Resources/IsometricGrid/TestGrid.tres"
const TILE_CATALOG_PATH := "res://Resources/TileCatalog.tres"
const BLOCK_CATALOG_PATH := "res://Resources/BlockCatalog.tres"
const FURNITURE_CATALOG_PATH := "res://Resources/FurnitureCatalog.tres"
const CARPET_CATALOG_PATH := "res://Resources/CarpetCatalog.tres"
const BLOCK_SCENE_PATH := "res://Scenes/Objects/Block.tscn"
const PLAYER_SCENE_PATH := "res://Scenes/Player/Player.tscn"
const SCRATCH_ROOT := "user://smoke_enemy_roster"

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
		print("ENEMY_ROSTER_SMOKE: OK")
	else:
		print("ENEMY_ROSTER_SMOKE: FAILED (%d)" % _failures.size())
		for failure in _failures:
			print("  FAIL: %s" % failure)

## Finds a live foe by persisted instance id.
func _foe_by_instance(manager: CombatManager, instance_id: int) -> CombatEnemy:
	for foe in manager.enemies:
		if is_instance_valid(foe) and foe.instance_id == instance_id:
			return foe
	return null

func _roster_records(manager: CombatManager, floor_id: StringName,
		coords: Vector2i) -> Array:
	var floor_entry: Dictionary = manager._enemy_roster.get(floor_id, {})
	var room_entry: Dictionary = floor_entry.get("rooms", {}).get(coords, {})
	return room_entry.get("enemies", [])

func _run_checks() -> void:
	_expect(_floor_manager != null and _room_world != null \
		and _player != null and _manager != null,
		"fixture refs missing")
	if _floor_manager == null or _manager == null:
		return

	# --- Three floors worth of layout on floor_a: rooms (0,0)+(0,1)
	# stay edge-connected so deleting (1,0) can't isolate the entry.
	var specs_a: Array[FloorRoomSpec] = [
		_spec(Vector2i(0, 0), Vector2i(0, 0), Vector2i(8, 8)),
		_spec(Vector2i(1, 0), Vector2i(8, 0), Vector2i(8, 8)),
		_spec(Vector2i(0, 1), Vector2i(0, 8), Vector2i(8, 8)),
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
	_expect(_player.room != null, "player has no room on floor_a")
	if _player.room == null:
		return

	var room_a0 := _room_world.get_room(Vector2i(0, 0))
	var room_a1 := _room_world.get_room(Vector2i(1, 0))
	_expect(room_a0 != null and room_a1 != null, "floor_a rooms missing")
	if room_a0 == null or room_a1 == null:
		return

	# --- Populate floor_a: manual spawn, second-room spawn, a
	# summoned enemy, and one director-seeded slime ---
	# Cells avoid the entry-room spawn point (center 4,4).
	var foe_s := _manager.spawn_enemy_at(room_a0, Vector2i(1, 1),
		EnemyCatalog.SLIME)
	_expect(foe_s != null, "manual slime spawn failed")
	var foe_g := _manager.spawn_enemy_at(room_a1, Vector2i(6, 6),
		EnemyCatalog.GREEN_SLIME)
	_expect(foe_g != null, "green slime spawn failed")
	if foe_s == null or foe_g == null:
		return
	foe_s._set_facing(Vector2i(-1, 0))
	_manager._roster_sync(foe_s)
	var summon_msg := _manager.summon_enemy_in_front(EnemyCatalog.WHITE_SLIME)
	_expect(summon_msg.ends_with("summoned."),
		"white slime summon failed: %s" % summon_msg)
	var foe_w: CombatEnemy = null
	for foe in _manager.enemies:
		if is_instance_valid(foe) and foe.enemy_id == EnemyCatalog.WHITE_SLIME:
			foe_w = foe
	_expect(foe_w != null, "summoned white slime missing from enemies")
	# One director-seeded slime in room_a0 — count is the MAX LIVE
	# population and foe_s already fills one slot, so cap 2 leaves
	# room for exactly one director spawn.
	_floor_manager.set_room_enemy_spawns(room_a0.room_coordinates, [
		{"enemy": "slime", "count": 2}])
	_manager._update_enemy_spawns(CombatManager.SPAWN_INTERVAL + 0.1)
	var seeded_slime := false
	for foe in _manager.enemies:
		if is_instance_valid(foe) and foe.room == room_a0 \
				and _manager._foe_catalog_id(foe) == EnemyCatalog.SLIME \
				and foe != foe_s:
			seeded_slime = true
	_expect(seeded_slime, "director did not seed the configured slime")
	var live_count := _manager.enemies.size()
	_expect(live_count >= 4, "expected >=4 floor_a enemies, got %d" % live_count)
	if foe_s == null:
		return

	# Capture persisted state before the switch.
	var s_id := foe_s.instance_id
	var s_local := room_a0.local_cell_coordinates(foe_s.world_cell)
	var g_id := foe_g.instance_id if foe_g != null else 0
	var g_local := Vector2i.ZERO
	if foe_g != null:
		g_local = room_a1.local_cell_coordinates(foe_g.world_cell)

	# An invalid roster record must be skipped (never relocated).
	var bad_rec := {
		"instance_id": 99999, "enemy_id": EnemyCatalog.SLIME,
		"local": Vector2i(200, 200), "elevation": 0.0,
		"facing": Vector2i(0, 1),
	}
	var floor_entry: Dictionary = _manager._enemy_roster.get(&"floor_a", {})
	var bad_rooms: Dictionary = floor_entry.get("rooms", {})
	var bad_room_entry: Dictionary = bad_rooms.get(Vector2i(0, 0), {})
	(bad_room_entry.get("enemies", []) as Array).append(bad_rec)

	# --- Switch to floor_b: every node despawns, roster survives ---
	_expect(_floor_manager.switch_floor(&"floor_b"), "switch to floor_b failed")
	_expect(_manager.enemies.is_empty(),
		"floor_b switch left %d enemies live" % _manager.enemies.size())
	var parked := _roster_records(_manager, &"floor_a", Vector2i(0, 0))
	_expect(parked.size() >= 2, "floor_a roster lost on switch")

	# An enemy spawned while floor_b is active lands in floor_b's
	# bucket — used later for the floor-deletion prune check.
	var room_b0 := _room_world.get_room(Vector2i(0, 0))
	_expect(room_b0 != null, "floor_b room missing")
	var foe_b: CombatEnemy = null
	if room_b0 != null:
		foe_b = _manager.spawn_enemy_at(room_b0, Vector2i(1, 1),
			EnemyCatalog.CRAWLER)
		_expect(foe_b != null, "floor_b crawler spawn failed")
	_expect(_roster_records(_manager, &"floor_b", Vector2i(0, 0)).size() == 1,
		"floor_b roster record missing")

	# --- Switch back: floor_a's living enemies restore. Room nodes
	# were freed by materialization — re-fetch before comparing. ---
	_expect(_floor_manager.switch_floor(&"floor_a"), "switch back to floor_a failed")
	var room_a0_new := _room_world.get_room(Vector2i(0, 0))
	var room_a1_new := _room_world.get_room(Vector2i(1, 0))
	_expect(room_a0_new != null and room_a1_new != null,
		"floor_a rooms not rematerialized")
	var restored := _manager.enemies.size()
	# live_count never included the bad record (roster-only). Expect
	# exactly the living set back — the invalid record is skipped.
	_expect(restored == live_count,
		"restore count wrong: %d live before, %d after (invalid record must be skipped)"
		% [live_count, restored])
	var foe_s2 := _foe_by_instance(_manager, s_id)
	_expect(foe_s2 != null, "slime instance_id %d not restored" % s_id)
	if foe_s2 != null and room_a0_new != null:
		_expect(_manager._foe_catalog_id(foe_s2) == EnemyCatalog.SLIME,
			"restored slime catalog id wrong")
		_expect(foe_s2.room == room_a0_new,
			"restored slime not bound to the rebuilt room")
		_expect(room_a0_new.local_cell_coordinates(foe_s2.world_cell) == s_local,
			"restored slime cell wrong: %s vs %s" % [
				str(room_a0_new.local_cell_coordinates(foe_s2.world_cell)), str(s_local)])
		_expect(foe_s2.facing == Vector2i(-1, 0),
			"restored slime facing wrong: %s" % str(foe_s2.facing))
	if foe_g != null and room_a1_new != null:
		var foe_g2 := _foe_by_instance(_manager, g_id)
		_expect(foe_g2 != null, "green slime instance_id %d not restored" % g_id)
		if foe_g2 != null:
			_expect(room_a1_new.local_cell_coordinates(foe_g2.world_cell) == g_local,
				"restored green slime cell wrong")
	# No duplicates: every instance id appears exactly once.
	var seen := {}
	var dup := false
	for foe in _manager.enemies:
		if seen.has(foe.instance_id):
			dup = true
		seen[foe.instance_id] = true
	_expect(not dup, "restored enemies contain duplicate instance ids")

	# --- Defeated stays dead + director never refills ---
	if foe_g != null:
		var foe_g2 := _foe_by_instance(_manager, g_id)
		if foe_g2 != null:
			# Same removal the death path performs (_on_attack_resolved).
			_manager._roster_remove(foe_g2)
			_manager.enemies.erase(foe_g2)
			foe_g2.queue_free()
			_manager._mark_enemies_dirty()
	var expected_alive := _manager.enemies.size()
	_expect(_floor_manager.switch_floor(&"floor_b"), "switch to floor_b (2) failed")
	_expect(_floor_manager.switch_floor(&"floor_a"), "switch back to floor_a (2) failed")
	_expect(_manager.enemies.size() == expected_alive,
		"restore count drifted after kill: %d -> %d" % [
			expected_alive, _manager.enemies.size()])
	_expect(_foe_by_instance(_manager, g_id) == null,
		"defeated green slime reappeared")
	# room_a0's slime population is back at its cap (foe_s + the
	# director slime) — waves spawn nothing new.
	var slimes_before := _manager._alive_count_in_room(
		_room_world.get_room(Vector2i(0, 0)), EnemyCatalog.SLIME)
	_manager._update_enemy_spawns(CombatManager.SPAWN_INTERVAL + 0.1)
	_manager._update_enemy_spawns(0.016)
	var slimes_after := _manager._alive_count_in_room(
		_room_world.get_room(Vector2i(0, 0)), EnemyCatalog.SLIME)
	_expect(slimes_after == slimes_before,
		"director spawned past the population cap: %d -> %d" % [slimes_before, slimes_after])

	# --- Room deletion prunes its roster bucket ---
	room_a1_new = _room_world.get_room(Vector2i(1, 0))
	_expect(room_a1_new != null, "room_a1 missing before delete")
	if room_a1_new != null:
		_expect(_floor_manager.remove_room_from_active_floor(Vector2i(1, 0)),
			"remove_room_from_active_floor failed")
	_manager._prune_roster()
	var a_rooms: Dictionary = _manager._enemy_roster.get(&"floor_a", {}).get("rooms", {})
	_expect(not a_rooms.has(Vector2i(1, 0)),
		"deleted room's roster bucket survived")

	# --- Floor deletion prunes its roster bucket ---
	_expect(_floor_manager.delete_floor(&"floor_b"), "delete_floor floor_b failed")
	_manager._prune_roster()
	_expect(not _manager._enemy_roster.has(&"floor_b"),
		"deleted floor's roster bucket survived")
	_expect(_manager._enemy_roster.has(&"floor_a"),
		"active floor's roster bucket was pruned")

	# --- Lifecycle: restored enemies fight at full HP ---
	# HP is encounter-local — a floor-switch restore rebuilds the
	# foe node (which has no HP field), so every Combatant must open
	# at max_hp. Re-engage room_a0's restored foes to prove it.
	var room_a0_final := _room_world.get_room(Vector2i(0, 0))
	_expect(room_a0_final != null, "room_a0 missing for re-engage")
	if room_a0_final != null:
		_player.room = room_a0_final
		_player.block_layer = room_a0_final.block_layer
		_player.room_world = _room_world
		_player.room_size = room_a0_final.size
		_player.place_at(Vector2i(2, 1), 0.0)
		_expect(_manager._can_interact(),
			"restored foes should offer an interact prompt")
		if _manager.try_interact():
			var session := _manager.session
			var all_full := session != null
			if session != null:
				for c in session.combatants:
					if c.team == CombatManager.ENEMY_TEAM \
							and c.hp != c.max_hp:
						all_full = false
			_expect(all_full,
				"restored enemies should all start at max_hp")
			if session != null:
				session.end_encounter()
		else:
			_expect(false, "try_interact failed against restored foes")

	# --- Restart semantics: the roster is in-memory only ---
	# A fresh CombatManager (process restart) holds no enemy state;
	# the spawn director repopulates purely from enemy_spawns.
	var reboot := CombatManager.new()
	root.add_child(reboot)
	_expect(reboot._enemy_roster.is_empty(),
		"fresh manager should start with an empty enemy roster")
	reboot.queue_free()
