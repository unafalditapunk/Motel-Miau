extends SceneTree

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
var _failures: Array[String] = []

func _initialize() -> void:
	_grid = load(GRID_PATH) as IsometricGrid
	_room = (load(ROOM_SCENE) as PackedScene).instantiate() as Room
	_room.grid = _grid
	_room.size = ROOM_SIZE
	_room.cell_origin = ROOM_ORIGIN
	var tile_catalog := load(TILE_CATALOG_PATH) as TileCatalog
	if tile_catalog != null:
		_room.default_tile = tile_catalog.get_definition(&"floor_iso")
	root.add_child(_room)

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
	root.add_child(_player)

	_manager = CombatManager.new()
	_manager.name = "CombatManager"
	root.add_child(_manager)
	_manager.bind_player(_player)
	_manager.enemy_turn_delay = 3600.0
	_player.combat_move_duration = 0.01

func _process(_delta: float) -> bool:
	_frames += 1
	if _frames < 3:
		return false
	_run_all()
	_report()
	quit()
	return true

func _run_all() -> void:
	_test_two_enemy_encounter()
	_test_turn_timer()
	_test_independent_enemy_turns()
	_test_click_targeting()
	_test_individual_defeat_keeps_fight()
	_test_victory_requires_all_dead()

func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)

func _w(local: Vector2i) -> Vector2i:
	return local + ROOM_ORIGIN

func _report() -> void:
	if _failures.is_empty():
		print("MULTI_ENEMY_COMBAT_SMOKE: OK")
	else:
		for failure in _failures:
			printerr("MULTI_ENEMY_COMBAT_SMOKE FAIL: " + failure)
		print("MULTI_ENEMY_COMBAT_SMOKE: %d failure(s)" % _failures.size())

func _combatant(id: StringName) -> Combatant:
	return _manager.session.get_combatant(id) if _manager.session != null else null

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
	_expect(_manager.ui._hg_time.text == "0",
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
	_expect(not CombatManager.any_active(self), "any_active should clear")
	_expect(not _player._world_ui_blocked(), "input should be restored")
