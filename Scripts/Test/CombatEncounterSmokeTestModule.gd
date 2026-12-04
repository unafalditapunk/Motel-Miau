extends "res://Scripts/Test/SmokeTestModule.gd"

## CombatEncounter smoke checks — extracted verbatim from
## CombatEncounterSmokeTest.gd so the combat-encounter group runner
## (CombatEncounterGroupSmokeTest.gd) can host them in one process.
## CombatEncounterSmokeTest.gd remains the standalone entry point.
##
## CombatEncounter smoke test: drives a real Player node and a
## CombatManager through the first playable encounter — interaction
## range, E-to-start (once), combat movement syncing the player,
## the deterministic enemy turn, attack/victory/defeat teardown, and
## the input guards. Same deterministic 8x8 room fixture as
## CombatSessionSmokeTest (world = local + (50,50)); the enemy sits at
## local (5,5), the player walks local (2,4) -> (3,4) to get in range.
##
## enemy_turn_delay is raised so the scheduled AI never fires; the
## test calls enemy_take_turn() directly for determinism.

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
var _frames := 0
var _phase := 0
var _wait_frames := 0

func initialize() -> void:
	test_name = &"CombatEncounterSmokeTest"
	marker = &"COMBAT_ENCOUNTER_SMOKE"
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
	# Fast steps so the animated path finishes within a few frames.
	_player.combat_move_duration = 0.01

func teardown() -> void:
	# Manager first: its UI/VFX/highlights/enemies are its children.
	if is_instance_valid(_manager):
		_manager.queue_free()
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
		# Wait for the combat walk animation to drain (real-time
		# duration), with a generous frame cap.
		if _player.combat_move_active and _wait_frames < 600:
			_wait_frames += 1
			return false
		_run_phase1()
		return true
	return false

func _run_phase0() -> void:
	_test_enemy_spawn_and_prompt()
	_test_encounter_start()
	_test_hover_move_feedback()
	_test_space_end_turn()
	_test_combat_move_starts_animation()

func _run_phase1() -> void:
	_test_combat_move_completes()
	_test_enemy_turn()
	_test_attack_and_victory()
	_test_defeat_and_cleanup()
	_test_stacked_foes_dedupe()
	_test_input_guards_after()

func _expect(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)

func _w(local: Vector2i) -> Vector2i:
	return local + ROOM_ORIGIN

# ------------------------------------------------------------------
# Interaction
# ------------------------------------------------------------------

func _test_enemy_spawn_and_prompt() -> void:
	var enemy := _manager.spawn_enemy_at(_room, Vector2i(5, 5))
	_expect(enemy != null, "spawn_enemy_at should create the enemy")
	if enemy == null:
		return
	_expect(enemy.world_cell == _w(Vector2i(5, 5)), "enemy world cell wrong")
	# Player at local (2,4) -> world (52,54); enemy (55,55): dist 3.
	_expect(not _manager._can_interact(), "prompt should be off out of range")
	_player.place_at(Vector2i(3, 4), 0.0)
	_expect(_manager._can_interact(), "prompt should be on in range")

# ------------------------------------------------------------------
# Encounter start
# ------------------------------------------------------------------

func _test_encounter_start() -> void:
	_expect(_manager.try_interact(), "E in range should start the encounter")
	var session := _manager.session
	_expect(session != null and session.state == CombatSession.State.ACTIVE,
		"session should be ACTIVE after interact")
	_expect(not _manager.try_interact(), "second interact must not duplicate")
	_expect(_manager.session == session, "second interact changed the session")
	var pc := _manager.player_combatant()
	var ec := _manager.enemy_combatant()
	_expect(pc != null and pc.id == CombatManager.PLAYER_ID, "player combatant missing")
	_expect(ec != null and ec.id == CombatManager.ENEMY_ID, "enemy combatant missing")
	_expect(pc != null and pc.cell == _w(Vector2i(3, 4)), "player combatant cell wrong")
	_expect(ec != null and ec.cell == _w(Vector2i(5, 5)), "enemy combatant cell wrong")
	# Lifecycle policy: every encounter starts enemies at max_hp —
	# enemy HP is encounter-local, never carried between fights.
	_expect(ec != null and ec.hp == ec.max_hp,
		"enemy should start at max_hp, got %d/%d"
		% [ec.hp if ec != null else -1, ec.max_hp if ec != null else -1])
	_expect(pc != null and pc.team == CombatManager.PLAYER_TEAM
		and ec != null and ec.team == CombatManager.ENEMY_TEAM, "teams wrong")
	_expect(_manager.player_turn_active(), "player should move first")
	# The slime flurries 2x4 per turn and this fixture forces several
	# enemy turns just to restore the player turn — pad HP so the
	# shared encounter survives them all.
	if pc != null:
		pc.hp = 999
	_expect(_manager.ui.is_combat_visible(), "combat UI should be visible")
	_expect(CombatManager.any_active(tree), "any_active should report combat")
	_expect(_player._world_ui_blocked(), "exploration input should be locked")

# ------------------------------------------------------------------
# Hover-driven movement feedback
# ------------------------------------------------------------------

## warp_mouse is a no-op under --headless, so the test injects the
## hovered world cell straight into the hover updater.
func _hover_world_cell(world_cell: Vector2i) -> void:
	_manager._update_move_hover_at(world_cell)

func _test_hover_move_feedback() -> void:
	var session := _manager.session
	var pc := _manager.player_combatant()
	if session == null or pc == null:
		_expect(false, "no session for hover test")
		return
	# Hovering the avatar (player turn): reachable markers appear.
	_hover_world_cell(pc.cell)
	_expect(not _manager.highlights.markers.is_empty(),
		"avatar hover should reveal reachable cell markers")
	# Hovering a reachable neighbor on the player's turn: path preview.
	var dest := _w(Vector2i(2, 4))
	var reachable := _manager.reachable_for_player()
	if reachable.has(dest):
		_hover_world_cell(dest)
		_expect(not _manager.highlights.preview.is_empty(),
			"reachable hover should draw the walk path")
	else:
		_expect(false, "adjacent cell should be reachable")
	# Hovering an unreachable cell: no path preview.
	_hover_world_cell(_w(Vector2i(0, 0)))
	_expect(_manager.highlights.preview.is_empty(),
		"unreachable hover should show no path")
	# Enemy turn: avatar hover still shows markers, but no path ever.
	_manager.player_end_turn()
	if session.is_turn(CombatManager.ENEMY_ID):
		_hover_world_cell(pc.cell)
		_expect(not _manager.highlights.markers.is_empty(),
			"avatar hover should reveal markers on the enemy turn too")
		_hover_world_cell(dest)
		_expect(_manager.highlights.preview.is_empty(),
			"no path preview off the player's turn")
	# Restore: run the enemy turn so the move test resumes on the
	# player's turn with fresh move/act.
	if session.is_turn(CombatManager.ENEMY_ID):
		_manager.enemy_take_turn()

## Space passes the turn through the same path as the End Turn
## button (CombatUI._handle_hotbar_key -> player_end_turn).
func _test_space_end_turn() -> void:
	var session := _manager.session
	if session == null or not _manager.player_turn_active():
		_expect(false, "no player turn for space test")
		return
	var key := InputEventKey.new()
	key.keycode = KEY_SPACE
	key.physical_keycode = KEY_SPACE
	key.pressed = true
	_manager.ui._unhandled_input(key)
	_expect(session.is_turn(CombatManager.ENEMY_ID),
		"Space should pass the turn to the enemy")
	# Restore the player's turn (fresh move/act) for the move test.
	if session.is_turn(CombatManager.ENEMY_ID):
		_manager.enemy_take_turn()
	_expect(_manager.player_turn_active(), "player turn not restored")

# ------------------------------------------------------------------
# Combat movement (player)
# ------------------------------------------------------------------

func _test_combat_move_starts_animation() -> void:
	var session := _manager.session
	if session == null:
		_expect(false, "no session for movement test")
		return
	var reachable := _manager.reachable_for_player()
	_expect(not reachable.is_empty(), "reachable cells should be non-empty")
	var dest := _w(Vector2i(2, 4))
	_expect(reachable.has(dest), "adjacent cell should be reachable")
	var result := _manager.player_move_to(dest)
	_expect(bool(result.get("ok", false)), "combat move should succeed")
	# Logical position commits immediately; the walk animates after.
	var pc := _manager.player_combatant()
	_expect(pc != null and pc.cell == dest, "combatant world cell not updated")
	_expect(_player.combat_move_active, "walk animation should be playing")
	_expect(_manager.player_visual_busy(), "player_visual_busy should report anim")
	# Locked while animating: second move, attack, and end turn refuse.
	var again := _manager.player_move_to(_w(Vector2i(3, 4)))
	_expect(not bool(again.get("ok", true)) and again.get("reason") == &"moving",
		"second move during animation must fail with 'moving'")
	var attack := _manager.player_attack()
	_expect(not bool(attack.get("ok", true)) and attack.get("reason") == &"moving",
		"attack during animation must fail with 'moving'")
	_manager.player_end_turn()
	_expect(session.is_turn(CombatManager.PLAYER_ID),
		"end turn during animation must be refused")
	# grid_position commits per step (same convention as exploration
	# _start_move): for this 1-step path it is already the destination.
	_expect(_player.grid_position == Vector2i(2, 4),
		"grid_position should track the step being walked")

func _test_combat_move_completes() -> void:
	var dest := _w(Vector2i(2, 4))
	_expect(not _player.combat_move_active, "walk animation should have finished")
	_expect(not _manager.player_visual_busy(), "player_visual_busy should clear")
	_expect(_player.grid_position == Vector2i(2, 4), "player local cell not updated")
	var pc := _manager.player_combatant()
	if pc == null:
		_expect(false, "player combatant missing after move")
		return
	_expect(pc.cell == dest, "combatant world cell mismatch")
	# Visual sync: the sprite must land exactly on the cell anchor.
	var expected := _grid.grid_to_screen_position(Vector2(dest), pc.elevation)
	_expect(_player.position.distance_to(expected) < 0.01,
		"player visual did not land on combat cell")
	var session := _manager.session
	if session == null:
		return
	_expect(pc.move_used, "move should consume the move")
	var attack := _manager.player_attack()
	_expect(not bool(attack.get("ok", true)), "out-of-range attack must fail")
	_expect(attack.get("reason") == &"out_of_range", "attack reason should be out_of_range")
	_expect(not pc.act_used, "failed attack must not consume the Act")

# ------------------------------------------------------------------
# Enemy turn
# ------------------------------------------------------------------

func _test_enemy_turn() -> void:
	_manager.player_end_turn()
	var session := _manager.session
	_expect(session != null and session.is_turn(CombatManager.ENEMY_ID),
		"turn should pass to the enemy")
	_expect(not _manager.player_turn_active(), "player turn should be over")
	var pc := _manager.player_combatant()
	var ec := _manager.enemy_combatant()
	var hp_before: int = pc.hp if pc != null else -1
	var cell_before: Vector2i = ec.cell if ec != null else Vector2i.ZERO
	_manager.enemy_take_turn()
	_expect(session != null and session.is_turn(CombatManager.PLAYER_ID),
		"turn should return to the player")
	_expect(ec != null and (ec.cell != cell_before or (pc != null and pc.hp < hp_before)),
		"enemy should have moved or attacked")
	if ec != null:
		_expect(_manager.enemy.world_cell == ec.cell, "enemy visual did not sync")
	_expect(pc != null and not pc.move_used and not pc.act_used,
		"new turn should reset move/act")

# ------------------------------------------------------------------
# Attack + victory
# ------------------------------------------------------------------

func _test_attack_and_victory() -> void:
	var session := _manager.session
	var pc := _manager.player_combatant()
	var ec := _manager.enemy_combatant()
	if session == null or pc == null or ec == null:
		_expect(false, "missing combatants for attack test")
		return
	# Deterministic adjacency: teleport both combatants next to each
	# other on open floor (world (52,55) / (53,55)).
	session.move_combatant_to(pc, _w(Vector2i(2, 5)), 0)
	session.move_combatant_to(ec, _w(Vector2i(3, 5)), 0)
	ec.hp = 2
	var hp_before: int = ec.hp
	var result := _manager.player_attack()
	_expect(bool(result.get("ok", false)), "adjacent attack should succeed")
	_expect(ec.hp == hp_before - CombatActionResolver.ATTACK_DAMAGE,
		"attack should deal exactly ATTACK_DAMAGE")
	_expect(pc.act_used, "successful attack must consume the Act")
	_expect(session.state == CombatSession.State.VICTORY,
		"lethal attack should end the encounter in VICTORY")
	_expect(_manager.session == null, "session should be torn down")
	_expect(_manager.enemy == null, "enemy should be despawned")
	_expect(not CombatManager.any_active(tree), "any_active should clear")
	_expect(not _player._world_ui_blocked(), "exploration input should return")
	_expect(not _manager.ui.is_combat_visible(), "combat panel should hide")
	# Victory schedules the chest drop — deferred while the foe's
	# death clip still plays, so either the chest already exists or
	# the wait list holds the dying foe.
	var chest := _manager._victory_chest
	_expect(chest != null or not _manager._chest_wait_foes.is_empty(),
		"victory should spawn or schedule the loot chest")
	_expect(chest == null or chest.get_parent() == _manager.vfx,
		"chest should be a world-space child of CombatVfx")
	if chest != null:
		# Loot payload API: the chest carries a {item_id: count}
		# dict rolled from the kills; take/set mutate it for the
		# loot UI's per-stack grabs.
		_expect(chest.loot() is Dictionary, "chest should expose a loot dict")
		chest.set_loot({&"test_material": 3})
		var stacks := chest.loot_stacks()
		_expect(stacks.size() == 1 and int(stacks[0]["count"]) == 3,
			"loot_stacks should report the payload, got %s" % str(stacks))
		chest.take_loot(&"test_material", 1)
		_expect(int(chest.loot().get(&"test_material", 0)) == 2,
			"take_loot should decrement the stack")
		# No Wallet/Inventory in this fixture — the grant voids the
		# loot so collect() still completes (legacy path).
		_expect(_manager._grant_loot({&"test_material": 1}).is_empty(),
			"grant without an economy should report nothing left")
		_expect(_manager._pending_loot.is_empty(),
			"pending loot should be cleared once the encounter ends")
		chest.set_loot({})
		_expect(chest.press_e(), "E on a shown chest must be consumed")

# ------------------------------------------------------------------
# Defeat + cleanup
# ------------------------------------------------------------------

func _test_defeat_and_cleanup() -> void:
	# Fresh encounter: new enemy, player steps next to it.
	var enemy := _manager.spawn_enemy_at(_room, Vector2i(6, 6))
	_expect(enemy != null, "second enemy should spawn")
	if enemy == null:
		return
	_player.place_at(Vector2i(5, 6), 0.0)
	_expect(_manager.try_interact(), "second encounter should start")
	var session := _manager.session
	var pc := _manager.player_combatant()
	var ec := _manager.enemy_combatant()
	if session == null or pc == null or ec == null:
		_expect(false, "second encounter missing combatants")
		return
	pc.hp = 2
	_manager.player_end_turn()
	_expect(session.is_turn(CombatManager.ENEMY_ID), "enemy should get the turn")
	_manager.enemy_take_turn()
	_expect(session.state == CombatSession.State.VICTORY
		and session.winning_team == CombatManager.ENEMY_TEAM,
		"enemy win should be VICTORY for the enemy team")
	# Defeat: the surviving enemy returns to the world — HP is
	# encounter-local, so "full HP" needs no restore.
	_expect(_manager.session == null, "defeat should tear down the encounter")
	_expect(is_instance_valid(enemy) and not enemy.is_queued_for_deletion(),
		"surviving enemy should remain in the world after defeat")
	_expect(_manager.enemy == enemy,
		"legacy enemy ref should point at the survivor")
	_expect(enemy.combatant_id == &"",
		"survivor should be released from its combatant id")
	# Re-engage the SAME foe: the new encounter must build its
	# Combatant at max_hp again.
	_expect(_manager._begin_encounter(_room),
		"surviving enemy should start a fresh encounter")
	var session2 := _manager.session
	var ec2 := _manager.enemy_combatant()
	if session2 == null or ec2 == null:
		_expect(false, "re-engagement missing combatants")
	else:
		_expect(ec2.hp == ec2.max_hp,
			"re-engaged enemy should start at max_hp, got %d/%d"
			% [ec2.hp, ec2.max_hp])
		# Escape (cancel): survivors also return to the world.
		session2.end_encounter()
		_expect(_manager.session == null,
			"escape should tear down the encounter")
		_expect(is_instance_valid(enemy) \
				and _manager.enemies.has(enemy),
			"surviving enemy should remain after escape")
	# Defeat never drops a chest — and clears any leftover one or
	# pending death-anim wait.
	_expect(_manager._victory_chest == null,
		"defeat must not leave a victory chest")
	_expect(_manager._chest_wait_foes.is_empty(),
		"defeat must cancel a pending chest drop")
	_expect(not CombatManager.any_active(tree), "any_active should clear after defeat")
	_expect(not _player._world_ui_blocked(), "input should be restored after defeat")
	# Remove the survivor so the stacked-foe and input-guard tests
	# see a foe-free room (same removal the death path performs).
	_manager._roster_remove(enemy)
	_manager.enemies.erase(enemy)
	enemy.queue_free()
	_manager._prune_enemies()
	_manager._mark_enemies_dirty()
	_manager._refresh_enemy_ref()
	_expect(_manager.enemy == null, "enemy ref should clear once foes are gone")

# ------------------------------------------------------------------
# Stacked foes: battle-start dedupe keeps add_combatant happy
# ------------------------------------------------------------------

func _test_stacked_foes_dedupe() -> void:
	# Two foes forced onto the same world cell (roster-restore edge
	# case): the encounter must still register — the dedupe pass bumps
	# the duplicate to a free cell instead of failing add_combatant.
	# Player is parked at local (5,6) by the defeat test — spawn the
	# foes on free cells within interact range of it.
	var foe_a := _manager.spawn_enemy_at(_room, Vector2i(5, 5))
	var foe_b := _manager.spawn_enemy_at(_room, Vector2i(4, 6))
	_expect(foe_a != null and foe_b != null, "dedupe foes should spawn")
	if foe_a == null or foe_b == null:
		return
	foe_b.world_cell = foe_a.world_cell
	_player.place_at(Vector2i(4, 5), 0.0)
	_expect(_manager.try_interact(), "stacked encounter should start")
	var session := _manager.session
	_expect(session != null and session.state == CombatSession.State.ACTIVE,
		"stacked encounter should reach ACTIVE")
	if session == null:
		return
	var cells := {}
	var unique := true
	for c in session.combatants:
		if cells.has(c.cell):
			unique = false
		cells[c.cell] = true
	_expect(unique, "combatant start cells must be unique: %s" % str(cells.keys()))
	_expect(_manager.enemy_combatants().size() == 2,
		"both stacked foes should join the fight")
	# Clean up: end the encounter and remove the foes so the
	# post-combat guard test sees a foe-free room.
	session.end_encounter()
	foe_a.queue_free()
	foe_b.queue_free()
	_manager._prune_enemies()
	_manager._mark_enemies_dirty()

# ------------------------------------------------------------------
# Post-combat exploration
# ------------------------------------------------------------------

func _test_input_guards_after() -> void:
	# Normal movement works again: a cardinal step through the real
	# Player path must succeed on open floor.
	var before := _player.grid_position
	_expect(_player.move_to(before + Vector2i(0, 1)),
		"player should move normally after combat")
	_expect(_player.grid_position == before + Vector2i(0, 1),
		"player position should advance")
	# And combat cannot restart without a live enemy in range.
	_expect(not _manager._can_interact(), "no prompt without an enemy")
