extends "res://Scripts/Test/SmokeTestModule.gd"

## EnemyWander smoke checks — extracted verbatim from
## EnemyWanderSmokeTest.gd so the combat-encounter group runner
## (CombatEncounterGroupSmokeTest.gd) can host them in one process.
## EnemyWanderSmokeTest.gd remains the standalone entry point.
##
## EnemyWander smoke test: the prototype enemy ambiently hops between
## standable room cells via CombatManager's wander driver — but only
## when spawn_prototype_enemy enabled it (spawn_enemy_at fixtures
## stay deterministic), never during an active encounter, and never
## onto/through the player's cell.
##
## Same deterministic 8x8 room fixture as CombatEncounterSmokeTest
## (world = local + (50,50)).

const ROOM_SCENE := "res://Scenes/World/Room.tscn"
const BLOCK_SCENE := "res://Scenes/Objects/Block.tscn"
const PLAYER_SCENE := "res://Scenes/Player/Player.tscn"
const GRID_PATH := "res://Resources/IsometricGrid/TestGrid.tres"
const BLOCK_CATALOG_PATH := "res://Resources/BlockCatalog.tres"
const FURNITURE_CATALOG_PATH := "res://Resources/FurnitureCatalog.tres"
const TILE_CATALOG_PATH := "res://Resources/TileCatalog.tres"
const ROOM_ORIGIN := Vector2i(50, 50)
const ROOM_SIZE := Vector2i(8, 8)

var _room: Room
var _blocks: BlockLayer
var _grid: IsometricGrid
var _player: Player
var _manager: CombatManager
var _chat: DebugChat
var _frames := 0
var _phase := 0
var _wait_frames := 0

func initialize() -> void:
	test_name = &"EnemyWanderSmokeTest"
	marker = &"ENEMY_WANDER_SMOKE"
	_grid = load(GRID_PATH) as IsometricGrid
	_room = (load(ROOM_SCENE) as PackedScene).instantiate() as Room
	_room.grid = _grid
	_room.size = ROOM_SIZE
	_room.cell_origin = ROOM_ORIGIN
	var tile_catalog := load(TILE_CATALOG_PATH) as TileCatalog
	if tile_catalog != null:
		_room.default_tile = tile_catalog.get_definition(&"floor_iso")
	tree.root.add_child(_room)

	_blocks = BlockLayer.new()
	_blocks.name = "BlockLayer"
	_blocks.grid = _grid
	_blocks.room = _room
	_blocks.room_size = ROOM_SIZE
	_blocks.cell_origin = ROOM_ORIGIN
	_blocks.compact_depth = true
	_blocks.block_scene = load(BLOCK_SCENE) as PackedScene
	_blocks.block_catalog = load(BLOCK_CATALOG_PATH) as BlockCatalog
	_blocks.furniture_catalog = load(FURNITURE_CATALOG_PATH) as FurnitureCatalog
	_room.add_child(_blocks)
	_room.block_layer = _blocks

	var chair := _blocks.furniture_catalog.get_definition(&"chair")
	_blocks.place_furniture(chair, Vector2i(3, 3), 0.0, 0)
	var standard := _blocks.get_definition(&"standard_block")
	_blocks.place_block(standard, Vector2i(3, 0), 0.0)
	_blocks.place_block(standard, Vector2i(3, 0), 1.0)

	_player = (load(PLAYER_SCENE) as PackedScene).instantiate() as Player
	_player.grid = _grid
	_player.block_layer = _blocks
	_player.room = _room
	_player.room_size = ROOM_SIZE
	_player.room_world = null
	_player.grid_position = Vector2i(2, 4)
	_player.elevation = 0.0
	tree.root.add_child(_player)

	_manager = CombatManager.new()
	_manager.name = "CombatManager"
	tree.root.add_child(_manager)
	_manager.bind_player(_player)
	_manager.enemy_turn_delay = 3600.0
	_chat = DebugChat.new()
	_chat.name = "DebugChat"
	tree.root.add_child(_chat)

func teardown() -> void:
	# Manager first: its UI/VFX/highlights/enemies are its children.
	if is_instance_valid(_manager):
		_manager.queue_free()
	if is_instance_valid(_chat):
		_chat.queue_free()
	if is_instance_valid(_player):
		_player.queue_free()
	if is_instance_valid(_room):
		_room.queue_free()

func process(_delta: float) -> bool:
	_frames += 1
	if _frames < 3:
		return false
	if _phase == 0:
		_phase = 1
		_run_phase0()
	elif _phase == 1:
		# Wait for the wander slide tween to drain, with a cap.
		var enemy := _manager.enemy
		if enemy != null and is_instance_valid(enemy) and enemy.is_moving() \
				and _wait_frames < 600:
			_wait_frames += 1
			return false
		_run_phase1()
		_phase = 2
	elif _phase == 2:
		_run_phase2()
		return true
	return false

func _run_phase0() -> void:
	_test_fixture_spawn_does_not_wander()
	_test_art_cache_shared_frames()
	_test_nearest_enemy_cache()
	_test_prototype_spawn_enables_wander()
	_test_wander_moves_enemy()

func _run_phase1() -> void:
	_test_wander_pauses_during_combat()

func _run_phase2() -> void:
	_test_summon_command()

func _expect(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)

func _w(local: Vector2i) -> Vector2i:
	return local + ROOM_ORIGIN

# ------------------------------------------------------------------
# Spawn gating
# ------------------------------------------------------------------

func _test_fixture_spawn_does_not_wander() -> void:
	var enemy := _manager.spawn_enemy_at(_room, Vector2i(5, 5))
	_expect(enemy != null, "spawn_enemy_at should create the enemy")
	_expect(not _manager.wander_enabled,
		"spawn_enemy_at must not enable wandering")
	if enemy == null:
		return
	var before := enemy.world_cell
	# Even with the cooldown forced to zero, the disabled flag wins.
	_manager._wander_cooldown = 0.0
	_manager._update_wander(0.016)
	_expect(enemy.world_cell == before,
		"disabled wander must not move the enemy")
	enemy.queue_free()

func _test_prototype_spawn_enables_wander() -> void:
	var enemy := _manager.spawn_prototype_enemy()
	_expect(enemy != null, "prototype spawn should find a cell")
	_expect(_manager.wander_enabled,
		"spawn_prototype_enemy should enable wandering")
	_expect(_manager.enemy == enemy, "manager should track the enemy")
	# The authored Idle pack should load as a looping multi-frame
	# clip (not the static rotations fallback).
	if enemy != null and enemy._visual != null \
			and enemy._visual.sprite_frames != null:
		var idle := enemy._visual.sprite_frames.get_frame_count(&"idle_south-west")
		_expect(idle == 8, "idle_south-west should have 8 frames, got %d" % idle)
		_expect(enemy._visual.sprite_frames.get_animation_loop(&"idle_south-west"),
			"idle clip should loop")

# ------------------------------------------------------------------
# Art cache + nearest-foe memo (spawn/scan optimizations)
# ------------------------------------------------------------------

func _test_art_cache_shared_frames() -> void:
	# warm_art_cache pre-builds every catalog pack; repeat calls are
	# no-ops (cached roots return early).
	CombatEnemy.warm_art_cache()
	var warmed := CombatEnemy._art_cache.size()
	CombatEnemy.warm_art_cache()
	_expect(CombatEnemy._art_cache.size() == warmed,
		"warm_art_cache should be idempotent, size %d -> %d"
		% [warmed, CombatEnemy._art_cache.size()])
	_expect(warmed > 0, "warm_art_cache should populate _art_cache")
	# Two foes of the same pack share ONE SpriteFrames resource —
	# proof the per-root cache (not per-enemy builds) is in use.
	var a := _manager.spawn_enemy_at(_room, Vector2i(0, 0),
		EnemyCatalog.GREEN_SLIME)
	var b := _manager.spawn_enemy_at(_room, Vector2i(1, 0),
		EnemyCatalog.GREEN_SLIME)
	_expect(a != null and b != null, "green slime pair should spawn")
	if a != null and b != null and a._visual != null and b._visual != null:
		_expect(a._visual.sprite_frames == b._visual.sprite_frames,
			"same-pack enemies should share SpriteFrames")
	for foe in [a, b]:
		if foe != null and is_instance_valid(foe):
			foe.queue_free()
			_manager.enemies.erase(foe)
	_manager._mark_enemies_dirty()
	_manager._refresh_enemy_ref()

func _test_nearest_enemy_cache() -> void:
	# Wander is still disabled this phase, so foe cells stay put.
	var near := _manager.spawn_enemy_at(_room, Vector2i(3, 4),
		EnemyCatalog.SLIME)
	var far := _manager.spawn_enemy_at(_room, Vector2i(6, 6),
		EnemyCatalog.SLIME)
	if near == null or far == null:
		_expect(false, "nearest-cache fixture spawns failed")
		return
	# Player at local (2,4): near is Chebyshev 1, far is 4.
	_expect(_manager._nearest_enemy_in_room() == near,
		"nearest should be the close slime")
	# Repeat call hits the memo — same instance, still correct.
	_expect(_manager._nearest_enemy_in_room() == near,
		"cached nearest should return the same foe")
	# Simulate the far foe hopping next to the player: move its
	# logical cell and bump the layout version like _wander_step does.
	far.world_cell = _w(Vector2i(3, 5))
	_manager._enemy_layout_version += 1
	# (3,5) is Chebyshev 2 from (2,4); near at (3,4) is still 1 —
	# move near away instead so far becomes strictly nearest.
	near.world_cell = _w(Vector2i(7, 7))
	_manager._enemy_layout_version += 1
	_expect(_manager._nearest_enemy_in_room() == far,
		"cache must invalidate when foe cells change")
	for foe in [near, far]:
		if is_instance_valid(foe):
			foe.queue_free()
			_manager.enemies.erase(foe)
	_manager._mark_enemies_dirty()
	_manager._refresh_enemy_ref()

# ------------------------------------------------------------------
# Wander movement
# ------------------------------------------------------------------

func _test_wander_moves_enemy() -> void:
	var enemy := _manager.enemy
	if enemy == null:
		_expect(false, "no enemy for wander test")
		return
	var spawn_cell := enemy.world_cell
	# Drive steps directly until the enemy actually hops (random
	# targets occasionally path back to a nearby cell — retry).
	var moved := false
	for i in 12:
		_manager._wander_cooldown = 0.0
		_manager._update_wander(0.016)
		if enemy.world_cell != spawn_cell:
			moved = true
			break
		if not enemy.is_moving():
			continue
		break
	_expect(moved, "wander should relocate the enemy within a few hops")
	# The destination must stay inside the room footprint.
	var local := _room.local_cell_coordinates(enemy.world_cell)
	_expect(_room.has_footprint_cell(local),
		"wander destination %s left the room" % local)
	# And never on the player's cell.
	_expect(enemy.world_cell != _w(_player.grid_position),
		"wander must not land on the player's cell")

# ------------------------------------------------------------------
# Combat pause
# ------------------------------------------------------------------

func _test_wander_pauses_during_combat() -> void:
	var enemy := _manager.enemy
	if enemy == null:
		_expect(false, "no enemy for combat-pause test")
		return
	# Park the player within interact range (Chebyshev 2) of wherever
	# the slime wandered to — try cardinal offsets until one lands
	# inside the room.
	var enemy_local := _room.local_cell_coordinates(enemy.world_cell)
	var spot := Vector2i(-1, -1)
	for offset in [Vector2i(2, 0), Vector2i(-2, 0), Vector2i(0, 2),
			Vector2i(0, -2), Vector2i(1, 1), Vector2i(-1, -1),
			Vector2i(1, -1), Vector2i(-1, 1)]:
		var candidate: Vector2i = enemy_local + offset
		if candidate.x >= 0 and candidate.y >= 0 \
				and candidate.x < ROOM_SIZE.x and candidate.y < ROOM_SIZE.y \
				and _room.has_footprint_cell(candidate):
			spot = candidate
			break
	if spot.x < 0:
		_expect(false, "no in-range cell found for interact test")
		return
	_player.place_at(spot, 0.0)
	if not _manager.try_interact():
		_expect(false, "encounter should start next to the enemy")
		return
	var session := _manager.session
	_expect(session != null, "session should be active")
	var cell_during_combat := enemy.world_cell
	_manager._wander_cooldown = 0.0
	_manager._update_wander(10.0)
	_expect(enemy.world_cell == cell_during_combat,
		"wander must not move the enemy during combat")
	# Victory teardown frees the enemy; wandering state is irrelevant.
	# Teleport both combatants onto the proven open cells from
	# CombatEncounterSmokeTest and land a lethal basic attack.
	var ec := _manager.enemy_combatant()
	var pc := _manager.player_combatant()
	if ec != null:
		ec.hp = 1
	if pc != null and ec != null:
		session.move_combatant_to(pc, _w(Vector2i(2, 5)), 0)
		session.move_combatant_to(ec, _w(Vector2i(3, 5)), 0)
		_manager.player_attack()
	_expect(_manager.session == null and _manager.enemy == null,
		"lethal attack should tear down the encounter")

# ------------------------------------------------------------------
# /summon slime (DebugChat -> CombatManager.summon_enemy_in_front)
# ------------------------------------------------------------------

func _test_summon_command() -> void:
	# Deterministic spot: player at local (2,4) facing east -> the
	# first standable cardinal is local (3,4), open floor in this
	# fixture.
	_player.place_at(Vector2i(2, 4), 0.0)
	_player.facing_direction = Vector2i(1, 0)
	_chat._on_text_submitted("/summon dog")
	_expect(_chat._history.text.begins_with("!Usage"),
		"unknown summon target should show usage, got '%s'"
		% _chat._history.text)
	_chat._on_text_submitted("/summon slime")
	var enemy := _manager.enemy
	_expect(enemy != null, "summon should spawn an enemy")
	if enemy == null:
		return
	_expect(enemy.world_cell == _w(Vector2i(3, 4)),
		"slime should spawn in front of the player, got %s"
		% enemy.world_cell)
	_expect(_manager.wander_enabled,
		"summoned enemy should ambiently wander")
	_expect(_chat._history.text.contains("summoned"),
		"history should confirm the summon, got '%s'" % _chat._history.text)
	# A second summon is allowed now that encounters support multiple
	# enemies — it must land on a DIFFERENT standable cell.
	_chat._on_text_submitted("/summon slime")
	_expect(_chat._history.text.contains("summoned"),
		"second summon should succeed, got '%s'" % _chat._history.text)
	_expect(_manager.enemies.size() == 2,
		"expected two live enemies, got %d" % _manager.enemies.size())
	var second := _manager.enemies[1] if _manager.enemies.size() > 1 else null
	if second != null:
		_expect(second.world_cell != enemy.world_cell,
			"second slime must not stack on the first")
	# Catalog summons: baby_blue_slime aliases the blue slime, the
	# green id spawns its own def (ranged hit-and-run stats).
	_chat._on_text_submitted("/summon baby_blue_slime")
	_expect(_chat._history.text.contains("summoned"),
		"baby_blue_slime alias should summon, got '%s'"
		% _chat._history.text)
	_chat._on_text_submitted("/summon baby_green_slime")
	_expect(_chat._history.text.contains("summoned"),
		"baby_green_slime should summon, got '%s'"
		% _chat._history.text)
	var green: CombatEnemy = null
	for foe in _manager.enemies:
		if is_instance_valid(foe) and foe.enemy_id == EnemyCatalog.GREEN_SLIME:
			green = foe
	_expect(green != null and green.display_name == "Baby Green Slime"
		and green.max_hp == 6,
		"green slime summon should carry catalog fields")
