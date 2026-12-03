extends "res://Scripts/Test/SmokeTestModule.gd"

## MultiEnemyCombat smoke checks — extracted verbatim from
## MultiEnemyCombatSmokeTest.gd so the combat-encounter group runner
## (CombatEncounterGroupSmokeTest.gd) can host them in one process.
## MultiEnemyCombatSmokeTest.gd remains the standalone entry point.
##
## MultiEnemyCombat smoke test: two enemies in one room join a single
## encounter — each gets its own Combatant (enemy / enemy_2), its own
## turn in spawn order, independent HP/position, click targeting picks
## the foe nearest the cursor, killing one does NOT end the fight,
## and victory requires ALL enemies dead.
##
## Same deterministic 8x8 room fixture as CombatEncounterSmokeTest
## (world = local + (50,50)). Enemy A spawns local (5,5), enemy B
## local (5,6); the player stands local (4,4) — Chebyshev 1 and 2.
## enemy_turn_delay is raised so the scheduled AI never fires; the
## test calls enemy_take_turn(id) directly for determinism.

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
var _mv_step := 0
var _gs_done := false
var _ws_done := false
var _wait_frames := 0

func initialize() -> void:
	test_name = &"MultiEnemyCombatSmokeTest"
	marker = &"MULTI_ENEMY_COMBAT_SMOKE"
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
		_run_all()
		return false
	# Phase 1: movement time-cost sequence. Every ACCEPTED move starts
	# a walk animation, so steps run one per drained-animation frame.
	if _player.combat_move_active and _wait_frames < 600:
		_wait_frames += 1
		return false
	_wait_frames = 0
	if _run_movement_step():
		return false
	if not _gs_done:
		_gs_done = true
		_test_green_slime_hit_and_run()
	if not _ws_done:
		_ws_done = true
		_test_white_slime_support()
	return true

func _run_all() -> void:
	_test_two_enemy_encounter()
	_test_turn_timer()
	_test_independent_enemy_turns()
	_test_action_time_budget()
	_test_click_targeting()
	_test_individual_defeat_keeps_fight()
	_test_victory_requires_all_dead()

func _expect(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)

func _w(local: Vector2i) -> Vector2i:
	return local + ROOM_ORIGIN

# ------------------------------------------------------------------
# Phase 1 — movement time costs (runs after _run_all, one step per
# frame so walk animations can drain between accepted moves)
# ------------------------------------------------------------------

func _mv_setup() -> void:
	var foe := _manager.spawn_enemy_at(_room, Vector2i(5, 5))
	_expect(foe != null, "movement test enemy should spawn")
	_player.place_at(Vector2i(3, 4), 0.0)
	_expect(_manager.try_interact(), "movement encounter should start")
	var session := _manager.session
	var pc := _manager.player_combatant()
	var ec := _manager.enemy_combatant()
	if session == null or pc == null or ec == null:
		_expect(false, "movement test missing combatants")
		return
	# Park on open floor: player local (1,1), foe local (7,7) — row
	# and column paths stay clear of the chair/blocks fixtures.
	session.move_combatant_to(pc, _w(Vector2i(1, 1)), 0)
	session.move_combatant_to(ec, _w(Vector2i(7, 7)), 0)
	_expect(_manager.player_turn_active(),
		"movement test needs the player turn")
	_expect(_manager.turn_time_left == CombatManager.TURN_TIME_SECONDS,
		"movement turn should open with a full clock")
	_expect(pc.move_cells_used == 0,
		"movement allowance should start empty")

## Returns true while steps remain; false when the sequence is done.
func _run_movement_step() -> bool:
	var session := _manager.session
	var pc := _manager.player_combatant()
	match _mv_step:
		0:
			_mv_setup()
			_mv_step = 1
			return true
		1:
			# 1-cell move costs exactly MOVE_TIME_PER_CELL seconds.
			var t0: float = _manager.turn_time_left
			var m1 := _manager.player_move_to(_w(Vector2i(2, 1)))
			_expect(bool(m1.get("ok", false)),
				"1-cell move should succeed: %s" % str(m1))
			_expect(is_equal_approx(_manager.turn_time_left,
					t0 - CombatManager.MOVE_TIME_PER_CELL),
				"1-cell move should cost %.1fs, got %.2f -> %.2f"
				% [CombatManager.MOVE_TIME_PER_CELL, t0,
					_manager.turn_time_left])
			_expect(pc != null and pc.move_cells_used == 1,
				"1-cell move should spend 1 cell")
			_mv_step = 2
			return true
		2:
			# A second command the SAME turn: 2 cells cost 2s and
			# stack onto the cumulative allowance (1 + 2 = 3) — which
			# is the whole 3-cell player budget. The clock ticks in
			# real time between steps, so assert the delta around
			# THIS action, not an absolute value.
			var t1: float = _manager.turn_time_left
			var m2 := _manager.player_move_to(_w(Vector2i(4, 1)))
			_expect(bool(m2.get("ok", false)),
				"2-cell move should succeed: %s" % str(m2))
			_expect(is_equal_approx(_manager.turn_time_left,
					t1 - 2.0 * CombatManager.MOVE_TIME_PER_CELL),
				"2-cell move should cost 2s, got %.2f -> %.2f"
				% [t1, _manager.turn_time_left])
			_expect(pc != null and pc.move_cells_used == 3,
				"split moves should accumulate to the cap, got %d"
				% (pc.move_cells_used if pc != null else -1))
			_mv_step = 3
			return true
		3:
			# Insufficient time refuses BEFORE the resolver: no cell
			# spent, no clock change, stable reason code.
			var cell_before_t: Vector2i = pc.cell if pc != null else Vector2i.ZERO
			_manager.turn_time_left = 0.5
			var broke := _manager.player_move_to(_w(Vector2i(4, 2)))
			_expect(not bool(broke.get("ok", true))
				and broke.get("reason") == &"no_time",
				"1-cell move with 0.5s left should fail no_time, got %s"
				% str(broke))
			_expect(is_equal_approx(_manager.turn_time_left, 0.5),
				"no_time move must not consume time")
			_expect(pc != null and pc.cell == cell_before_t
				and pc.move_cells_used == 3,
				"no_time move must not move or spend cells")
			_manager.turn_time_left = 12.0
			_mv_step = 4
			return true
		4:
			# The 3-cell budget is already spent: the next cell is
			# refused by the resolver (move_allowance), free.
			var cell_before_c: Vector2i = pc.cell if pc != null else Vector2i.ZERO
			var t2: float = _manager.turn_time_left
			var capped := _manager.player_move_to(_w(Vector2i(4, 2)))
			_expect(not bool(capped.get("ok", true))
				and capped.get("reason") == &"move_allowance",
				"move past the 3-cell cap should fail move_allowance, got %s"
				% str(capped))
			_expect(is_equal_approx(_manager.turn_time_left, t2)
				and pc != null and pc.cell == cell_before_c
				and pc.move_cells_used == 3,
				"move_allowance must not move, spend cells, or time")
			_mv_step = 5
			return true
		5:
			# Allowance stays exhausted for the rest of the turn.
			var cell_before_a: Vector2i = pc.cell if pc != null else Vector2i.ZERO
			var t3: float = _manager.turn_time_left
			var over := _manager.player_move_to(_w(Vector2i(4, 3)))
			_expect(not bool(over.get("ok", true))
				and over.get("reason") == &"move_allowance",
				"move past the allowance should fail move_allowance, got %s"
				% str(over))
			_expect(is_equal_approx(_manager.turn_time_left, t3)
				and pc != null and pc.cell == cell_before_a
				and pc.move_cells_used == 3,
				"move_allowance must not move, spend cells, or time")
			# Invalid path (the chair cell) is also free.
			var bad := _manager.player_move_to(_w(Vector2i(3, 3)))
			_expect(not bool(bad.get("ok", true))
				and bad.get("reason") == &"unreachable",
				"chair move should fail unreachable, got %s" % str(bad))
			_expect(is_equal_approx(_manager.turn_time_left, t3)
				and pc != null and pc.move_cells_used == 3,
				"invalid move must not consume time or cells")
			_expect(_manager.reachable_for_player().is_empty(),
				"reachable set should be empty at the movement cap")
			_mv_step = 6
			return true
		6:
			# The allowance resets only when the next player turn
			# begins — one full round must pass first.
			_manager.player_end_turn()
			_expect(session != null and session.is_turn(CombatManager.ENEMY_ID),
				"turn should pass to the foe")
			_manager.enemy_take_turn()
			_expect(_manager.player_turn_active(),
				"turn should return to the player")
			_expect(pc != null and pc.move_cells_used == 0,
				"new player turn must reset move_cells_used, got %d"
				% (pc.move_cells_used if pc != null else -1))
			_expect(_manager.turn_time_left == CombatManager.TURN_TIME_SECONDS,
				"new player turn should reset the clock")
			_expect(not _manager.reachable_for_player().is_empty(),
				"reachable set should refill on the new turn")
			_mv_step = 7
			return true
		7:
			# Auto-expiration must NOT interrupt an active walk: the
			# accepted move animates, the clock hits zero mid-step,
			# and player_end_turn is refused until the tween drains.
			var mv := _manager.player_move_to(_w(Vector2i(5, 2)))
			_expect(bool(mv.get("ok", false)),
				"expiry-test move should succeed: %s" % str(mv))
			_expect(_manager.player_visual_busy(),
				"walk animation should be running")
			_manager.turn_time_left = 0.001
			var resets_before := _manager.turn_reset_count
			_manager._tick_turn_timer(0.01)
			_expect(_manager.player_turn_active(),
				"turn must not end while the walk animates")
			_expect(_manager.turn_reset_count == resets_before,
				"refused expiry must not bump the reset counter")
			_expect(is_equal_approx(_manager.turn_time_left, 0.0),
				"clock should sit at zero while the walk finishes")
			_mv_step = 8
			return true
		8:
			# Once the animation drains, the per-frame retry lands the
			# deferred end_turn and the foe's turn begins.
			if session != null:
				_expect(session.is_turn(CombatManager.ENEMY_ID),
					"expired clock should end the turn after the walk, got %s"
					% str(session.current_combatant().id
						if session.current_combatant() != null else &"none"))
				# WASD must not move the player off-turn.
				var off_cell: Vector2i = pc.cell if pc != null else Vector2i.ZERO
				_manager._unhandled_input(_key(KEY_A))
				_expect(pc != null and pc.cell == off_cell,
					"WASD on the enemy turn must not move")
			_manager.enemy_take_turn()
			_expect(_manager.player_turn_active(),
				"turn should return to the player for the WASD test")
			_mv_step = 9
			return true
		9:
			# WASD steps one cardinal cell through the normal action
			# path: same 1s + 1-cell cost as a click-move.
			var before: Vector2i = pc.cell if pc != null else Vector2i.ZERO
			var t4: float = _manager.turn_time_left
			_manager._unhandled_input(_key(KEY_A))
			_expect(pc != null and pc.cell == before + Vector2i(-1, 0),
				"KEY_A should step one cell, got %s -> %s"
				% [before, pc.cell if pc != null else Vector2i.ZERO])
			_expect(pc != null and pc.move_cells_used == 1,
				"WASD step should spend 1 cell, got %d"
				% (pc.move_cells_used if pc != null else -1))
			_expect(is_equal_approx(_manager.turn_time_left,
					t4 - CombatManager.MOVE_TIME_PER_CELL),
				"WASD step should cost 1s")
			_mv_step = 10
			return true
		10:
			# A held-key echo repeats the request once the previous
			# walk has drained (the frame wait guarantees that).
			var before2: Vector2i = pc.cell if pc != null else Vector2i.ZERO
			var echo := _key(KEY_D)
			echo.echo = true
			_manager._unhandled_input(echo)
			_expect(pc != null and pc.cell == before2 + Vector2i(1, 0),
				"held-key echo should step one cell back, got %s -> %s"
				% [before2, pc.cell if pc != null else Vector2i.ZERO])
			_expect(pc != null and pc.move_cells_used == 2,
				"echo step should stack onto the allowance")
			_mv_step = 11
			return false
	return false

func _key(keycode: Key) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = true
	return ev

# ------------------------------------------------------------------
# Baby Green Slime: ranged attack + hit-and-run AI + 3-cell budget
# ------------------------------------------------------------------

func _test_green_slime_hit_and_run() -> void:
	# The movement encounter is still live — end it cleanly first.
	# Its surviving foe persists now, so clear the room explicitly.
	if _manager.session != null:
		_manager.session.end_encounter()
	_clear_live_enemies()
	var foe := _manager.spawn_enemy_at(_room, Vector2i(2, 6),
		EnemyCatalog.GREEN_SLIME)
	_expect(foe != null, "green slime should spawn")
	if foe == null:
		return
	_expect(foe.display_name == "Baby Green Slime" and foe.max_hp == 6,
		"green slime catalog fields wrong: %s / %d"
		% [foe.display_name, foe.max_hp])
	# Park the player within interact range (dist 2) of the slime.
	_player.place_at(Vector2i(4, 5), 0.0)
	_expect(_manager.try_interact(), "green slime encounter should start")
	var session := _manager.session
	var pc := _manager.player_combatant()
	var ec := _manager.enemy_combatant()
	if session == null or pc == null or ec == null:
		_expect(false, "green slime combatants missing")
		return
	_expect(ec.move_budget == 3,
		"green slime should have a 3-cell move budget, got %d"
		% ec.move_budget)
	# Player opens the fight — pass the turn so the slime acts.
	_manager.player_end_turn()
	_expect(session.is_turn(ec.id), "slime should hold the turn")
	# Turn 1: in range already -> shoot (1 dmg) then retreat.
	var hp_before: int = pc.hp
	var dist_before := CombatGrid.get_distance(ec.cell, pc.cell)
	_manager.enemy_take_turn(ec.id)
	_expect(pc.hp == hp_before - 1,
		"slime should deal 1 damage, got %d -> %d" % [hp_before, pc.hp])
	var dist_after := CombatGrid.get_distance(ec.cell, pc.cell)
	_expect(dist_after > dist_before,
		"hit-and-run slime should retreat, dist %d -> %d"
		% [dist_before, dist_after])
	# Turn 2: the slime starts beyond melee range after its retreat,
	# so a landed hit proves the ranged attack (range 3, not adjacency).
	_manager.player_end_turn()
	if not session.is_turn(ec.id):
		_expect(false, "turn should return to the slime")
		return
	hp_before = pc.hp
	dist_before = CombatGrid.get_distance(ec.cell, pc.cell)
	_expect(dist_before > 1,
		"slime should be beyond melee range, dist %d" % dist_before)
	_manager.enemy_take_turn(ec.id)
	_expect(pc.hp == hp_before - 1,
		"ranged slime should deal 1 damage again, got %d -> %d"
		% [hp_before, pc.hp])

# ------------------------------------------------------------------
# Baby White Slime: support AI — heal ally every 2 turns + range-2
# ------------------------------------------------------------------

func _test_white_slime_support() -> void:
	if _manager.session != null:
		_manager.session.end_encounter()
	# The cancelled green-slime fight leaves its survivor behind —
	# clear it so white/blue are the only combatants.
	_clear_live_enemies()
	# White support slime west, blue melee slime south — both join.
	var white := _manager.spawn_enemy_at(_room, Vector2i(1, 6),
		EnemyCatalog.WHITE_SLIME)
	var blue := _manager.spawn_enemy_at(_room, Vector2i(4, 6))
	_expect(white != null and blue != null,
		"white/blue slimes should spawn")
	if white == null or blue == null:
		return
	# Player local (4,5): blue is adjacent (dist 1), white is dist 3 —
	# beyond its range-2 attack, inside its approach budget.
	_player.place_at(Vector2i(4, 5), 0.0)
	_expect(_manager.try_interact(), "support encounter should start")
	var session := _manager.session
	var pc := _manager.player_combatant()
	var wc := session.get_combatant(&"enemy") if session != null else null
	var bc := session.get_combatant(&"enemy_2") if session != null else null
	if session == null or pc == null or wc == null or bc == null:
		_expect(false, "support combatants missing")
		return
	# Turn order: player -> white(enemy) -> blue(enemy_2) -> player.
	# turns_taken counts turns BEGINNAN — white's first starts now.
	# Wound the blue ally BEFORE white's first turn: the support heal
	# procs immediately (turns 1, 3, 5 — first turn included).
	bc.hp = 5
	_manager.player_end_turn()
	_expect(wc.turns_taken == 1, "white's first turn should count 1")
	_manager.enemy_take_turn(&"enemy")
	# 5 + 4 clamps at blue's max HP (8).
	_expect(bc.hp == 8,
		"white should heal the wounded ally on her FIRST turn +4 (clamped), got hp %d"
		% bc.hp)
	# White closes to range 2 and hits for 1 (not melee damage 2).
	_expect(pc.hp == CombatManager.PLAYER_HP - 1,
		"white should deal 1 damage from range 2, got hp %d" % pc.hp)
	# Blue's melee turn: adjacent, flurry 2 x 4 = 8 damage.
	_manager.enemy_take_turn(&"enemy_2")
	_expect(pc.hp == CombatManager.PLAYER_HP - 9,
		"blue should follow with 2x4 flurry damage, got hp %d" % pc.hp)
	# Wound blue again: white's SECOND turn is off-cooldown — no heal,
	# but she still attacks for 1.
	bc.hp = 5
	_manager.player_end_turn()
	_expect(session.is_turn(wc.id), "turn should return to white")
	_expect(wc.turns_taken == 2, "white's second turn should count 2")
	_manager.enemy_take_turn(&"enemy")
	_expect(bc.hp == 5,
		"white must NOT heal on cooldown turn, got hp %d" % bc.hp)
	_expect(pc.hp == CombatManager.PLAYER_HP - 10,
		"white should attack again for 1, got hp %d" % pc.hp)

func _combatant(id: StringName) -> Combatant:
	return _manager.session.get_combatant(id) if _manager.session != null else null

## Removes every live foe the way the death path does. Surviving
## enemies now persist after encounter teardown (lifecycle policy),
## so tests that cancel a fight and need a foe-free room must clear
## them explicitly.
func _clear_live_enemies() -> void:
	for foe in _manager.enemies.duplicate():
		if is_instance_valid(foe):
			_manager._roster_remove(foe)
			_manager.enemies.erase(foe)
			foe.queue_free()
	_manager._prune_enemies()
	_manager._mark_enemies_dirty()

# ------------------------------------------------------------------
# Encounter with two enemies
# ------------------------------------------------------------------

func _test_two_enemy_encounter() -> void:
	var foe_a := _manager.spawn_enemy_at(_room, Vector2i(5, 5))
	var foe_b := _manager.spawn_enemy_at(_room, Vector2i(5, 6))
	_expect(foe_a != null and foe_b != null, "both enemies should spawn")
	if foe_a == null or foe_b == null:
		return
	_expect(_manager.enemies.size() == 2,
		"manager should track both enemies, got %d" % _manager.enemies.size())
	_expect(_manager.enemy == foe_a,
		"legacy enemy ref should point at the first spawn")
	# Stacked spawn must be refused.
	_expect(_manager.spawn_enemy_at(_room, Vector2i(5, 5)) == null,
		"spawn on an occupied cell must be refused")
	_player.place_at(Vector2i(4, 4), 0.0)
	_expect(_manager._can_interact(), "prompt should be on in range")
	_expect(_manager.try_interact(), "E in range should start the encounter")
	var session := _manager.session
	_expect(session != null and session.state == CombatSession.State.ACTIVE,
		"session should be ACTIVE")
	_expect(session.combatants.size() == 3,
		"session should hold player + 2 enemies, got %d" % session.combatants.size())
	var ec_a := _combatant(CombatManager.ENEMY_ID)
	var ec_b := _combatant(&"enemy_2")
	_expect(ec_a != null and ec_b != null,
		"enemy combatants enemy/enemy_2 missing")
	if ec_a == null or ec_b == null:
		return
	_expect(ec_a.team == CombatManager.ENEMY_TEAM
		and ec_b.team == CombatManager.ENEMY_TEAM, "foe teams wrong")
	_expect(ec_a.cell != ec_b.cell, "foes must not share a cell")
	_expect(ec_a.id != ec_b.id, "foe ids must be unique")
	_expect(foe_a.combatant_id == CombatManager.ENEMY_ID
		and foe_b.combatant_id == &"enemy_2",
		"foe nodes should carry their combatant ids")
	_expect(_manager.enemy_combatants().size() == 2,
		"enemy_combatants should list both foes")
	_expect(_manager.player_turn_active(), "player should move first")
	_expect(_manager.ui.is_combat_visible(), "combat UI should be visible")
	# Health orb: visible, full-HP frame (tile000), numeric readout.
	_expect(_manager.ui._orb.visible, "health orb should be visible")
	_expect(_manager.ui._orb_hp.text == "20/20",
		"orb should read 20/20, got '%s'" % _manager.ui._orb_hp.text)
	_expect(_manager.ui._orb_tex.texture != null
		and _manager.ui._orb_tex.texture == _manager.ui._orb_textures[0],
		"full HP should show the first orb frame")
	# Frames are cropped to their opaque pixels (source tiles carry
	# transparent padding) — 56x63, not the raw 64x64.
	var orb_size: Vector2 = _manager.ui._orb_textures[0].get_size()
	_expect(orb_size == Vector2(56, 63),
		"orb frame should be cropped to 56x63, got %s" % orb_size)
	# Half HP lands mid-pack: ratio 0.5 -> index round(0.5*13) = 7.
	_manager.ui._set_orb(10, 20)
	_expect(_manager.ui._orb_tex.texture == _manager.ui._orb_textures[7],
		"half HP should show orb frame 7")
	_expect(_manager.ui._orb_hp.text == "10/20",
		"orb should read 10/20, got '%s'" % _manager.ui._orb_hp.text)
	_manager.ui._set_orb(20, 20)
	# Turn clock + hourglass: full 15s on the opening player turn.
	_expect(_manager.turn_time_left == CombatManager.TURN_TIME_SECONDS,
		"player turn should open with a full clock, got %s"
		% _manager.turn_time_left)
	_manager.ui._update_hourglass(0.016)
	_expect(_manager.ui._hg.visible,
		"hourglass should show on the player's turn")
	_expect(_manager.ui._hg_time.text == "15",
		"hourglass should read 15, got '%s'" % _manager.ui._hg_time.text)
	_expect(_manager.ui._hg_tex.texture != null
		and _manager.ui._hg_tex.texture == _manager.ui._hg_textures[0],
		"full clock should show the first hourglass frame")
	# Pad HP for the REST of this shared encounter: the tests below
	# force many enemy turns and the slime flurries 2x4 per turn —
	# keep the player alive for the whole suite. (Orb asserts above
	# already ran against the real 20/20.)
	var pc_pad := _combatant(CombatManager.PLAYER_ID)
	if pc_pad != null:
		pc_pad.hp = 999

# ------------------------------------------------------------------
# Turn clock: 15s per player turn, expiry auto-ends the turn
# ------------------------------------------------------------------

func _test_turn_timer() -> void:
	var session := _manager.session
	if session == null:
		_expect(false, "no session for timer test")
		return
	# Expire the clock: the player turn should auto-end into the
	# first foe's turn.
	_manager._tick_turn_timer(CombatManager.TURN_TIME_SECONDS + 1.0)
	_expect(session.is_turn(CombatManager.ENEMY_ID),
		"clock expiry should pass the turn to the first foe")
	# The clock freezes on enemy turns.
	_manager._tick_turn_timer(5.0)
	_expect(_manager.turn_time_left == 0.0,
		"clock should stay at 0 during the enemy turn")
	# Drive both foe turns; the player's next turn resets the clock.
	_manager.enemy_take_turn()
	if session.is_turn(&"enemy_2"):
		_manager.enemy_take_turn(&"enemy_2")
	_expect(_manager.player_turn_active(),
		"turn should return to the player after both foes acted")
	_expect(_manager.turn_time_left == CombatManager.TURN_TIME_SECONDS,
		"clock should reset to full on each player turn, got %s"
		% _manager.turn_time_left)
	# Ending the player turn fires the hourglass reset clip; the
	# widget stays up and holds the clip's last frame through the
	# enemy turns instead of hiding.
	var resets_before := _manager.turn_reset_count
	_manager.player_end_turn()
	_expect(_manager.turn_reset_count == resets_before + 1,
		"ending the player turn should bump the reset counter")
	_manager.ui._update_hourglass(0.016)
	_expect(_manager.ui._hg.visible,
		"hourglass should stay visible through the reset")
	_expect(_manager.ui._hg_tex.texture
		== _manager.ui._hg_reset_textures[0],
		"reset clip should start at frame 0")
	_manager.ui._update_hourglass(1.0)
	_expect(_manager.ui._hg.visible,
		"hourglass should hold through enemy turns")
	var last_reset := _manager.ui._hg_reset_textures.size() - 1
	_expect(_manager.ui._hg_tex.texture
		== _manager.ui._hg_reset_textures[last_reset],
		"reset clip should hold its last frame")
	_expect(_manager.ui._hg_time.text == "00",
		"held frame should read 0, got '%s'" % _manager.ui._hg_time.text)

# ------------------------------------------------------------------
# Independent turns: player -> enemy -> enemy_2 -> player
# ------------------------------------------------------------------

func _test_independent_enemy_turns() -> void:
	var session := _manager.session
	if session == null:
		_expect(false, "no session for turn test")
		return
	_manager.player_end_turn()
	_expect(session.is_turn(CombatManager.ENEMY_ID),
		"first foe should take the first enemy turn")
	var ec_a := _combatant(CombatManager.ENEMY_ID)
	var ec_b := _combatant(&"enemy_2")
	var cell_a: Vector2i = ec_a.cell if ec_a != null else Vector2i.ZERO
	var cell_b: Vector2i = ec_b.cell if ec_b != null else Vector2i.ZERO
	_manager.enemy_take_turn()
	_expect(session.is_turn(&"enemy_2"),
		"second foe should take its own turn next")
	_manager.enemy_take_turn(&"enemy_2")
	_expect(_manager.player_turn_active(),
		"turn should return to the player after both foes acted")
	# Each foe acted on ITS combatant: separate cells, separate ids,
	# and the turn pointer visited both in spawn order.
	if ec_a != null and ec_b != null:
		_expect(ec_a.cell != ec_b.cell,
			"foes must not end stacked after their turns")
		_expect(ec_a.id == CombatManager.ENEMY_ID and ec_b.id == &"enemy_2",
			"foe combatant ids should be stable per spawn order")

# ------------------------------------------------------------------
# Action-time budget: accepted actions cost time, rejects are free,
# and the clock — not a flag — limits how many fit in a turn
# ------------------------------------------------------------------

func _test_action_time_budget() -> void:
	var session := _manager.session
	var pc := _manager.player_combatant()
	var ec_b := _combatant(&"enemy_2")
	if session == null or pc == null or ec_b == null:
		_expect(false, "missing combatants for budget test")
		return
	if not _manager.player_turn_active():
		_expect(false, "budget test needs the player turn")
		return
	var cost := _manager.action_time_cost(&"attack")
	# Deterministic board: player (54,55), foe B adjacent (54,56).
	session.move_combatant_to(pc, _w(Vector2i(4, 5)), 0)
	session.move_combatant_to(ec_b, _w(Vector2i(4, 6)), 0)
	var t0: float = _manager.turn_time_left
	# Accepted attack consumes exactly its cost.
	var hp_b: int = ec_b.hp
	var atk := _manager.player_attack(&"enemy_2")
	_expect(bool(atk.get("ok", false)), "attack should land")
	_expect(ec_b.hp == hp_b - 2, "attack should deal 2")
	_expect(is_equal_approx(_manager.turn_time_left, t0 - cost),
		"attack should consume %.1fs, got %.2f -> %.2f"
		% [cost, t0, _manager.turn_time_left])
	# A second attack in the SAME turn is allowed — the old
	# one-action rule is gone; only the clock limits the turn.
	var atk2 := _manager.player_attack(&"enemy_2")
	_expect(bool(atk2.get("ok", false)),
		"repeat attack should succeed under the time budget")
	_expect(is_equal_approx(_manager.turn_time_left, t0 - 2.0 * cost),
		"second attack should consume another %.1fs" % cost)
	# Failed/invalid actions consume NOTHING: out-of-range attack.
	var far_cell := _w(Vector2i(4, 6))
	session.move_combatant_to(ec_b, _w(Vector2i(7, 7)), 0)
	var t_mid: float = _manager.turn_time_left
	var miss := _manager.player_attack(&"enemy_2")
	_expect(not bool(miss.get("ok", true))
		and miss.get("reason") == &"out_of_range",
		"out-of-range attack should fail, got %s" % str(miss))
	_expect(is_equal_approx(_manager.turn_time_left, t_mid),
		"failed attack must not consume time")
	# Insufficient time refuses BEFORE the resolver: no damage, no
	# clock change, stable reason code.
	session.move_combatant_to(ec_b, far_cell, 0)
	var hp_b2: int = ec_b.hp
	_manager.turn_time_left = cost - 0.25
	var broke := _manager.player_attack(&"enemy_2")
	_expect(not bool(broke.get("ok", true))
		and broke.get("reason") == &"no_time",
		"attack with <cost left should fail no_time, got %s" % str(broke))
	_expect(ec_b.hp == hp_b2, "no_time attack must not deal damage")
	_expect(is_equal_approx(_manager.turn_time_left, cost - 0.25),
		"no_time refusal must not consume time")
	var no_move := _manager.player_move_to(_w(Vector2i(4, 4)))
	_expect(not bool(no_move.get("ok", true))
		and no_move.get("reason") == &"no_time",
		"move with <cost left should fail no_time")
	# Restore the clock for the remaining phases.
	_manager.turn_time_left = CombatManager.TURN_TIME_SECONDS
	# Voluntary end still works and resets the clock next player turn.
	_manager.player_end_turn()
	_expect(not _manager.player_turn_active(),
		"voluntary end should pass the turn")
	if session.is_turn(CombatManager.ENEMY_ID):
		_manager.enemy_take_turn()
	if session.is_turn(&"enemy_2"):
		_manager.enemy_take_turn(&"enemy_2")
	_expect(_manager.player_turn_active(), "turn should cycle back")
	_expect(_manager.turn_time_left == CombatManager.TURN_TIME_SECONDS,
		"clock should reset to full on the next player turn")

# ------------------------------------------------------------------
# Click targeting picks the foe nearest the cursor
# ------------------------------------------------------------------

func _test_click_targeting() -> void:
	var session := _manager.session
	var pc := _manager.player_combatant()
	var ec_a := _combatant(CombatManager.ENEMY_ID)
	var ec_b := _combatant(&"enemy_2")
	if session == null or pc == null or ec_a == null or ec_b == null:
		_expect(false, "missing combatants for targeting test")
		return
	# Deterministic board: player (54,55); foe A parked far east,
	# foe B adjacent south — only B is a legal attack target.
	session.move_combatant_to(pc, _w(Vector2i(4, 5)), 0)
	session.move_combatant_to(ec_a, _w(Vector2i(7, 5)), 0)
	session.move_combatant_to(ec_b, _w(Vector2i(4, 6)), 0)
	# _enemy_at_click: a click near B resolves to B, not A.
	var picked := _manager._enemy_at_click(_w(Vector2i(5, 7)), 1)
	_expect(picked != null and picked.id == &"enemy_2",
		"click near foe B should target enemy_2, got %s"
		% (picked.id if picked != null else &"none"))
	# Real click path: ATTACK mode + click resolves player_attack on B.
	_manager.select_attack_mode()
	var hp_b_before: int = ec_b.hp
	var hp_a_before: int = ec_a.hp
	var handled := _manager.handle_world_click(_w(Vector2i(5, 7)))
	_expect(handled, "ATTACK-mode click should be consumed")
	_expect(ec_b.hp < hp_b_before,
		"click attack should damage foe B (%d -> %d)" % [hp_b_before, ec_b.hp])
	_expect(ec_a.hp == hp_a_before,
		"click attack must not damage foe A")
	_expect(pc.act_used, "successful attack must consume the Act")

# ------------------------------------------------------------------
# Killing one foe leaves the fight running
# ------------------------------------------------------------------

func _test_individual_defeat_keeps_fight() -> void:
	var session := _manager.session
	var ec_b := _combatant(&"enemy_2")
	if session == null or ec_b == null:
		_expect(false, "missing foe B for defeat test")
		return
	# Fresh player turn (the targeting attack spent the Act).
	_manager.player_end_turn()
	if session.is_turn(CombatManager.ENEMY_ID):
		_manager.enemy_take_turn()
	if session.is_turn(&"enemy_2"):
		_manager.enemy_take_turn(&"enemy_2")
	_expect(_manager.player_turn_active(), "player turn not restored")
	if session.state != CombatSession.State.ACTIVE:
		_expect(false, "encounter should still be active before the kill")
		return
	# Re-park foe B next to the player and make the hit lethal.
	var pc := _manager.player_combatant()
	var ec_a := _combatant(CombatManager.ENEMY_ID)
	session.move_combatant_to(pc, _w(Vector2i(4, 5)), 0)
	session.move_combatant_to(ec_b, _w(Vector2i(4, 6)), 0)
	ec_b.hp = 1
	var result := _manager.player_attack(&"enemy_2")
	_expect(bool(result.get("ok", false)), "lethal attack on foe B should land")
	_expect(not ec_b.is_alive(), "foe B should be defeated")
	_expect(session.state == CombatSession.State.ACTIVE,
		"encounter must NOT end while foe A lives")
	_expect(_manager.session != null, "session should still exist")
	_expect(_manager.enemy_combatants().size() == 1,
		"only foe A should remain, got %d" % _manager.enemy_combatants().size())
	# Foe A still gets its own turn after B's death (dead foes are
	# skipped by turn advancement).
	_manager.player_end_turn()
	_expect(session.is_turn(CombatManager.ENEMY_ID),
		"surviving foe should still take turns")
	_manager.enemy_take_turn()
	_expect(_manager.player_turn_active(),
		"turn should cycle back to the player")
	_expect(ec_a != null and ec_a.is_alive(), "foe A should be untouched")

# ------------------------------------------------------------------
# Victory only when every enemy is dead
# ------------------------------------------------------------------

func _test_victory_requires_all_dead() -> void:
	var session := _manager.session
	var pc := _manager.player_combatant()
	var ec_a := _combatant(CombatManager.ENEMY_ID)
	if session == null or pc == null or ec_a == null:
		_expect(false, "missing combatants for victory test")
		return
	if not _manager.player_turn_active():
		# If the foe's turn just resolved differently, pass once more.
		_manager.player_end_turn()
		if session.is_turn(CombatManager.ENEMY_ID):
			_manager.enemy_take_turn()
	# Park foe A adjacent and make the hit lethal.
	session.move_combatant_to(pc, _w(Vector2i(4, 5)), 0)
	session.move_combatant_to(ec_a, _w(Vector2i(5, 5)), 0)
	ec_a.hp = 1
	var result := _manager.player_attack()
	_expect(bool(result.get("ok", false)),
		"no-arg attack should default to the first living foe")
	_expect(session.state == CombatSession.State.VICTORY,
		"killing the last foe should end in VICTORY")
	_expect(_manager.session == null, "session should be torn down")
	_expect(not _manager.ui._orb.visible,
		"health orb should hide when the battle ends")
	_expect(_manager.enemies.is_empty(),
		"all combat enemies should be despawned, got %d" % _manager.enemies.size())
	_expect(_manager.enemy == null, "legacy enemy ref should clear")
	_expect(not CombatManager.any_active(tree), "any_active should clear")
	_expect(not _player._world_ui_blocked(), "input should be restored")
