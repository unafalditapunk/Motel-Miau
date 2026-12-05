extends "res://Scripts/Test/SmokeTestModule.gd"

## CombatHotbar smoke checks — extracted verbatim from
## CombatHotbarSmokeTest.gd so the combat-encounter group runner
## (CombatEncounterGroupSmokeTest.gd) can host them in one process.
## CombatHotbarSmokeTest.gd remains the standalone entry point.
##
## CombatHotbar smoke test: drives a real Player + CombatManager +
## CharacterProgression through the new hotbar UI — slot building,
## number-key selection, two-step targeting (arm -> confirm via
## re-press or target click), enemy/ally target tiles, Escape cancel,
## unavailable-state reasons, and teardown hiding the hotbar.
##
## Same deterministic 8x8 room fixture as CombatEncounterSmokeTest
## (world = local + (50,50)); player local (3,4), enemy local (5,5)
## — Chebyshev distance 2, inside Putrid Phlegm's range 3 but outside
## Frenzy's range 1 (tests teleport the combatants adjacent later).
## enemy_turn_delay is raised; the test calls enemy_take_turn()
## directly. Saves are redirected to a wiped user:// smoke dir.

const ROOM_SCENE := "res://Scenes/World/Room.tscn"
const BLOCK_SCENE := "res://Scenes/Objects/Block.tscn"
const PLAYER_SCENE := "res://Scenes/Player/Player.tscn"
const GRID_PATH := "res://Resources/IsometricGrid/TestGrid.tres"
const BLOCK_CATALOG_PATH := "res://Resources/BlockCatalog.tres"
const FURNITURE_CATALOG_PATH := "res://Resources/FurnitureCatalog.tres"
const TILE_CATALOG_PATH := "res://Resources/TileCatalog.tres"
const SMOKE_DIR := "user://smoke_combat_hotbar"
const ROOM_ORIGIN := Vector2i(50, 50)
const ROOM_SIZE := Vector2i(8, 8)

var _room: Room
var _blocks: BlockLayer
var _grid: IsometricGrid
var _player: Player
var _manager: CombatManager
var _progression: CharacterProgression
var _frames := 0
var _saved_floor_root := ""
var _saved_save_dir := ""

func initialize() -> void:
	test_name = &"CombatHotbarSmokeTest"
	marker = &"COMBAT_HOTBAR_SMOKE"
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

	_player = (load(PLAYER_SCENE) as PackedScene).instantiate() as Player
	_player.grid = _grid
	_player.block_layer = _blocks
	_player.room = _room
	_player.room_size = ROOM_SIZE
	_player.room_world = null
	_player.grid_position = Vector2i(3, 4)
	_player.elevation = 0.0
	tree.root.add_child(_player)

	# Clean progression: level 3 -> Frenzy, Putrid Phlegm,
	# Drowsiness equipped (auto-equip on level-up).
	_saved_floor_root = FloorSaveSystem.save_root
	_saved_save_dir = RoomSaveSystem.save_dir
	FloorSaveSystem.save_root = SMOKE_DIR.path_join("floors")
	RoomSaveSystem.save_dir = SMOKE_DIR.path_join("saves")
	_wipe_dir(SMOKE_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SMOKE_DIR))
	_progression = CharacterProgression.new()
	_progression.name = "CharacterProgression"
	tree.root.add_child(_progression)
	_progression.set_level(3)

	_manager = CombatManager.new()
	_manager.name = "CombatManager"
	tree.root.add_child(_manager)
	_manager.bind_player(_player)
	_manager.character_progression = _progression
	_manager.enemy_turn_delay = 3600.0
	_player.combat_move_duration = 0.01

func teardown() -> void:
	# Manager first: its UI/VFX/highlights/enemies are its children.
	if is_instance_valid(_manager):
		_manager.queue_free()
	if is_instance_valid(_progression):
		_progression.queue_free()
	if is_instance_valid(_player):
		_player.queue_free()
	if is_instance_valid(_room):
		_room.queue_free()

func _wipe_dir(path: String) -> void:
	var abs := ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs):
		return
	var dir := DirAccess.open(abs)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		var child := abs.path_join(entry)
		if dir.current_is_dir():
			_wipe_dir(child)
		else:
			DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(abs)

func process(_delta: float) -> bool:
	_frames += 1
	if _frames < 3:
		return false
	_run_checks()
	FloorSaveSystem.save_root = _saved_floor_root
	RoomSaveSystem.save_dir = _saved_save_dir
	return true

func _expect(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)

func _w(local: Vector2i) -> Vector2i:
	return local + ROOM_ORIGIN

func _key(keycode: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = true
	event.echo = false
	return event

func _ui() -> CombatUI:
	return _manager.ui

func _enemy_cell() -> Vector2i:
	return _manager.enemy_combatant().cell

## Ends the player turn and resolves the deterministic enemy turn,
## returning control to the player.
func _pass_turn() -> void:
	_manager.player_end_turn()
	_manager.enemy_take_turn()

func _run_checks() -> void:
	_test_encounter_and_slots()
	_test_number_key_targeting()
	_test_out_of_range_rejected()
	_test_escape_cancels()
	_test_cancel_on_invalid_confirm()
	_test_drowsiness_key()
	_test_bonus_damage_via_hotbar()
	_test_ability_time_costs()
	_test_unavailable_reason()
	_test_target_tiles()
	_test_victory_hides_hotbar()

# ------------------------------------------------------------------
# Encounter + slot building
# ------------------------------------------------------------------

func _test_encounter_and_slots() -> void:
	var enemy := _manager.spawn_enemy_at(_room, Vector2i(5, 5))
	_expect(enemy != null, "enemy should spawn")
	_expect(_manager.try_interact(), "encounter should start")
	# HP headroom: the enemy AI hits for 8 every round (2x4 flurry)
	# and the test needs it alive until the victory check. The player
	# also takes those hits across many forced turns — pad both.
	var ec := _manager.enemy_combatant()
	ec.max_hp = 30
	ec.hp = 30
	_manager.player_combatant().hp = 999
	var ui := _ui()
	_expect(ui.is_combat_visible(), "combat UI should be visible")
	_expect(ui._toolbar.visible, "hotbar should be visible")
	# Turn banner + roster: the opening turn was announced and both
	# living combatants (player first — it opens the fight) have rows.
	_expect(ui._banner.visible and ui._banner.text != "",
		"turn banner should be showing, got '%s'" % ui._banner.text)
	var roster_rows: Array = ui.roster.rows if ui.roster != null else []
	_expect(ui._roster.visible and roster_rows.size() == 2,
		"roster should list 2 combatants, got %d" % roster_rows.size())
	_expect(roster_rows[0]["c"].id == CombatManager.PLAYER_ID,
		"roster should lead with the player")
	# Level 3 progression equips three abilities in unlock order.
	_expect(ui._slot_ids == [&"frenzy", &"putrid_phlegm", &"drowsiness"],
		"slot ids wrong: %s" % str(ui._slot_ids))
	_expect(ui._slot_buttons.size() == 3, "expected 3 slot buttons")
	# Slots are icon + keycap number — no cost badges or uses
	# counters are drawn (see CombatUI._make_slot).

# ------------------------------------------------------------------
# Number-key selection + targeting
# ------------------------------------------------------------------

func _test_number_key_targeting() -> void:
	var ui := _ui()
	# KEY_2 arms Putrid Phlegm (index 1); distance 2 <= range 3.
	ui._unhandled_input(_key(KEY_2))
	_expect(ui.armed_ability == &"putrid_phlegm",
		"key 2 should arm phlegm, got %s" % ui.armed_ability)
	_expect(ui.target_mode == CombatUI.TargetMode.ATTACK,
		"arming should enter ATTACK target mode")
	# Click the enemy's cell -> resolver validates and executes.
	var ec := _manager.enemy_combatant()
	var hp_before: int = ec.hp
	_expect(_manager.handle_world_click(_enemy_cell()), "enemy click should be handled")
	_expect(ec.hp == hp_before - 1, "phlegm should deal 1 damage")
	_expect(_manager.player_combatant().act_used, "act should be consumed")
	_expect(ui.armed_ability == &"" and ui.target_mode == CombatUI.TargetMode.IDLE,
		"successful use should release the armed ability")
	_pass_turn()

func _test_out_of_range_rejected() -> void:
	var ui := _ui()
	# The enemy AI closed to melee during _pass_turn — reset to a
	# deterministic distance-2 setup first.
	var pc := _manager.player_combatant()
	var ec := _manager.enemy_combatant()
	_manager.session.move_combatant_to(pc, _w(Vector2i(3, 4)), 0)
	_manager.session.move_combatant_to(ec, _w(Vector2i(5, 5)), 0)
	# KEY_1 arms Frenzy (range 1); distance 2 must reject the click.
	ui._unhandled_input(_key(KEY_1))
	_expect(ui.armed_ability == &"frenzy", "key 1 should arm frenzy")
	var hp_before: int = ec.hp
	_manager.handle_world_click(_enemy_cell())
	_expect(ec.hp == hp_before, "out-of-range click must not deal damage")
	_expect(ui.armed_ability == &""
		and ui.target_mode == CombatUI.TargetMode.IDLE,
		"invalid click should deselect the skill")
	# Re-arm, teleport adjacent, then the same click works.
	ui._unhandled_input(_key(KEY_1))
	_manager.session.move_combatant_to(pc, _w(Vector2i(4, 5)), 0)
	_manager.session.move_combatant_to(ec, _w(Vector2i(5, 5)), 0)
	_manager.handle_world_click(_enemy_cell())
	_expect(ec.hp == hp_before - 2, "adjacent frenzy should deal 2")
	_pass_turn()

# ------------------------------------------------------------------
# Escape + Drowsiness
# ------------------------------------------------------------------

func _test_escape_cancels() -> void:
	var ui := _ui()
	ui._unhandled_input(_key(KEY_1))
	_expect(ui.armed_ability == &"frenzy", "frenzy should arm")
	ui._unhandled_input(_key(KEY_ESCAPE))
	_expect(ui.target_mode == CombatUI.TargetMode.IDLE
		and ui.armed_ability == &"",
		"escape should cancel targeting")

func _test_cancel_on_invalid_confirm() -> void:
	var ui := _ui()
	var session := _manager.session
	var ec := _manager.enemy_combatant()
	# Park the foe far outside Frenzy's range — arming still works
	# (the preview shows), but there is nothing valid to confirm.
	session.move_combatant_to(ec, _w(Vector2i(0, 0)), 0)
	ui._unhandled_input(_key(KEY_1))
	_expect(ui.armed_ability == &"frenzy", "frenzy should arm")
	# Re-press with no valid target: deselect instead of staying
	# armed on an error.
	ui._unhandled_input(_key(KEY_1))
	_expect(ui.target_mode == CombatUI.TargetMode.IDLE
		and ui.armed_ability == &"",
		"confirm with no valid target should deselect")
	# Same via a world click that hits no valid target cell.
	ui._unhandled_input(_key(KEY_1))
	_manager.handle_world_click(_w(Vector2i(0, 0)))
	_expect(ui.target_mode == CombatUI.TargetMode.IDLE
		and ui.armed_ability == &"",
		"click on invalid cell should deselect")
	# Restore a deterministic board for the next test.
	session.move_combatant_to(ec, _w(Vector2i(5, 5)), 0)

func _test_drowsiness_key() -> void:
	var ui := _ui()
	var session := _manager.session
	# KEY_3 is Drowsiness: self/no-range -> arms ALLY targeting and
	# marks the player's cell; a second press (or a click on the
	# player) resolves it — ends the turn, grants the +2 bonus.
	# Its catalog cost is 1s.
	var t_before: float = _manager.turn_time_left
	ui._unhandled_input(_key(KEY_3))
	_expect(ui.armed_ability == &"drowsiness",
		"drowsiness should arm, got %s" % ui.armed_ability)
	_expect(ui.target_mode == CombatUI.TargetMode.ALLY,
		"self ability should enter ALLY mode, got %s" % ui.target_mode)
	_expect(is_equal_approx(_manager.turn_time_left, t_before),
		"arming must not consume time")
	# Button-confirm: pressing the same key again casts on the player.
	ui._unhandled_input(_key(KEY_3))
	var pc := _manager.player_combatant()
	_expect(is_equal_approx(_manager.turn_time_left, t_before),
		"drowsiness should consume no time, got %.2f -> %.2f"
		% [t_before, _manager.turn_time_left])
	_expect(pc.skillset.drowsiness_bonus == CombatSkillset.DROWSINESS_BONUS,
		"drowsiness should grant the bonus")
	_expect(session.is_turn(CombatManager.ENEMY_ID),
		"drowsiness should end the turn immediately")
	# The bonus survives the enemy turn and empowers the next attack.
	_manager.enemy_take_turn()
	_expect(session.is_turn(CombatManager.PLAYER_ID),
		"turn should return to the player")
	_expect(pc.skillset.drowsiness_bonus == CombatSkillset.DROWSINESS_BONUS,
		"bonus must persist through the enemy turn")

# ------------------------------------------------------------------
# Bonus damage through the hotbar
# ------------------------------------------------------------------

func _test_bonus_damage_via_hotbar() -> void:
	var ui := _ui()
	var ec := _manager.enemy_combatant()
	var hp_before: int = ec.hp
	# KEY_1 -> Frenzy, now adjacent from the earlier teleport.
	ui._unhandled_input(_key(KEY_1))
	_manager.handle_world_click(_enemy_cell())
	_expect(ec.hp == hp_before - 4,
		"frenzy should deal 4 (2+2 bonus), got %d->%d" % [hp_before, ec.hp])
	_expect(_manager.player_combatant().skillset.drowsiness_bonus == 0,
		"bonus must be consumed")
	_pass_turn()

# ------------------------------------------------------------------
# Ability time costs (phase 3)
# ------------------------------------------------------------------

func _test_ability_time_costs() -> void:
	var ui := _ui()
	var session := _manager.session
	var pc := _manager.player_combatant()
	var ec := _manager.enemy_combatant()
	if session == null or pc == null or ec == null:
		_expect(false, "missing combatants for cost test")
		return
	# Every catalog ability prices through action_time_cost —
	# including the passive (free) and the level-5 ultimate.
	_expect(is_equal_approx(_manager.action_time_cost(&"ability", &"frenzy"), 2.0),
		"frenzy should cost 2s")
	_expect(is_equal_approx(_manager.action_time_cost(&"ability", &"putrid_phlegm"), 3.0),
		"phlegm should cost 3s")
	_expect(is_equal_approx(_manager.action_time_cost(&"ability", &"drowsiness"), 0.0),
		"drowsiness should cost nothing")
	_expect(is_equal_approx(_manager.action_time_cost(&"ability", &"little_sacrifice"), 4.0),
		"sacrifice should cost 4s")
	_expect(is_equal_approx(_manager.action_time_cost(&"ability", &"hope"), 0.0),
		"passive hope should cost nothing")
	# Slots carry icon + keycap number only — cost badges stay
	# removed; action_time_cost coverage above still applies.
	# Deterministic adjacency for the execution checks.
	session.move_combatant_to(pc, _w(Vector2i(4, 5)), 0)
	session.move_combatant_to(ec, _w(Vector2i(5, 5)), 0)
	# Successful Frenzy consumes exactly its catalog cost.
	var t0: float = _manager.turn_time_left
	var hp0: int = ec.hp
	ui._unhandled_input(_key(KEY_1))
	_manager.handle_world_click(_enemy_cell())
	_expect(ec.hp == hp0 - 2, "frenzy should deal 2 damage")
	_expect(is_equal_approx(_manager.turn_time_left, t0 - 2.0),
		"frenzy should consume 2s, got %.2f -> %.2f"
		% [t0, _manager.turn_time_left])
	# Failed execution costs NOTHING: park the foe out of Phlegm's
	# range 3 and click — the resolver rejects for free.
	session.move_combatant_to(ec, _w(Vector2i(0, 0)), 0)
	var t1: float = _manager.turn_time_left
	var hp1: int = ec.hp
	ui._unhandled_input(_key(KEY_2))
	_manager.handle_world_click(_enemy_cell())
	_expect(ec.hp == hp1, "out-of-range phlegm must not deal damage")
	_expect(is_equal_approx(_manager.turn_time_left, t1),
		"failed ability must not consume time")
	_expect(ui.armed_ability == &""
		and ui.target_mode == CombatUI.TargetMode.IDLE,
		"invalid click should deselect the skill")
	_expect(_manager._pending_ability_fx == &"",
		"failed ability must not leak its VFX tint")
	# Insufficient time refuses before the resolver: Frenzy costs 2s
	# but only 1.5 remain — the slot can't even arm, and a direct
	# manager call rejects with no_time, no damage, no clock change.
	session.move_combatant_to(ec, _w(Vector2i(5, 5)), 0)
	ui._unhandled_input(_key(KEY_ESCAPE))
	_manager.turn_time_left = 1.5
	ui._unhandled_input(_key(KEY_1))
	_expect(ui._slot_unusable_reason(&"frenzy") == &"no_time",
		"unaffordable slot should report no_time")
	_expect(ui.armed_ability == &"",
		"unaffordable slot must not arm")
	var hp2: int = ec.hp
	var broke := _manager.player_use_ability(&"frenzy", ec.id)
	_expect(not bool(broke.get("ok", true))
		and broke.get("reason") == &"no_time",
		"direct ability call should fail no_time, got %s" % str(broke))
	_expect(ec.hp == hp2, "no_time ability must not deal damage")
	_expect(is_equal_approx(_manager.turn_time_left, 1.5),
		"no_time refusal must not consume time")
	# Boundary: an action costing EXACTLY the remaining time is
	# allowed (< not <=), drains the clock to zero, and expiry ends
	# the turn on the next tick — enemy turns only start after.
	_manager.turn_time_left = 2.0
	var exact := _manager.player_use_ability(&"frenzy", ec.id)
	_expect(bool(exact.get("ok", false)),
		"exact-fit frenzy should land: %s" % str(exact))
	_expect(is_equal_approx(_manager.turn_time_left, 0.0),
		"exact-fit should drain the clock to 0")
	_manager._tick_turn_timer(0.01)
	_expect(session.is_turn(CombatManager.ENEMY_ID),
		"zero clock should end the turn")
	_manager.enemy_take_turn()
	_expect(_manager.player_turn_active(),
		"turn should cycle back to the player")
	_expect(_manager.turn_time_left == CombatManager.TURN_TIME_SECONDS,
		"next player turn should reset the clock")

# ------------------------------------------------------------------
# Unavailable states
# ------------------------------------------------------------------

func _test_unavailable_reason() -> void:
	var ui := _ui()
	# Land one action, then drain the turn clock below a single
	# action's cost — ability keys must surface a reason, not arm.
	ui._unhandled_input(_key(KEY_1))
	_manager.handle_world_click(_enemy_cell())
	_manager.turn_time_left = _manager.action_time_cost(
		&"ability", &"putrid_phlegm") - 0.5
	ui._unhandled_input(_key(KEY_2))
	_expect(ui._slot_unusable_reason(&"putrid_phlegm") == &"no_time",
		"slot without time should report no_time")
	_expect(ui.armed_ability == &"",
		"unusable slot must not arm")
	# Fresh turn for the victory check.
	_pass_turn()

# ------------------------------------------------------------------
# Targeting tiles (enemy/ally cell markers)
# ------------------------------------------------------------------

func _test_target_tiles() -> void:
	var ui := _ui()
	var session := _manager.session
	var pc := _manager.player_combatant()
	var ec := _manager.enemy_combatant()
	if session == null or pc == null or ec == null:
		_expect(false, "missing combatants for tile test")
		return
	# Deterministic adjacency, then arm Frenzy: the foe's cell gets
	# the enemy target tile.
	session.move_combatant_to(pc, _w(Vector2i(4, 5)), 0)
	session.move_combatant_to(ec, _w(Vector2i(5, 5)), 0)
	ui._unhandled_input(_key(KEY_1))
	_manager._update_move_hover_at(_w(Vector2i(4, 5)))
	var foe_pos: Vector2 = _manager._cell_canvas_pos(ec.cell)
	var saw_enemy := false
	for m in _manager.highlights.markers:
		if m.get("texture") == _manager._enemy_target_tile \
				and m.get("pos") == foe_pos:
			saw_enemy = true
	_expect(saw_enemy, "armed attack should tile the valid target")
	# Park the foe out of Frenzy's range 1 -> no valid targets -> the
	# enemy tile disappears entirely.
	session.move_combatant_to(ec, _w(Vector2i(0, 0)), 0)
	_manager._update_move_hover_at(_w(Vector2i(4, 6)))
	var saw_any := false
	for m in _manager.highlights.markers:
		if m.get("texture") == _manager._enemy_target_tile:
			saw_any = true
	_expect(not saw_any, "out-of-range foe must not be tiled")
	# Restore adjacency and disarm before the self-ability checks.
	session.move_combatant_to(ec, _w(Vector2i(5, 5)), 0)
	ui._unhandled_input(_key(KEY_ESCAPE))
	# Drowsiness arms ALLY mode: the player's own cell gets the
	# ally target tile.
	ui._unhandled_input(_key(KEY_3))
	_manager._update_move_hover_at(_manager._player_world_cell())
	var player_pos: Vector2 = _manager._cell_canvas_pos(
		_manager._player_world_cell())
	var saw_ally := false
	for m in _manager.highlights.markers:
		if m.get("texture") == _manager._ally_target_tile \
				and m.get("pos") == player_pos:
			saw_ally = true
	_expect(saw_ally, "self ability should tile the player's cell")
	# Click-confirm path: clicking the player's cell casts it.
	_manager.handle_world_click(_manager._player_world_cell())
	_expect(pc.skillset.drowsiness_bonus == CombatSkillset.DROWSINESS_BONUS,
		"click on self should cast Drowsiness")
	_expect(session.is_turn(CombatManager.ENEMY_ID),
		"Drowsiness should end the turn")
	_manager.enemy_take_turn()
	_expect(_manager.player_turn_active(), "turn should return to player")

# ------------------------------------------------------------------
# Victory teardown
# ------------------------------------------------------------------

func _test_victory_hides_hotbar() -> void:
	var ui := _ui()
	var ec := _manager.enemy_combatant()
	if ec == null:
		_expect(false, "enemy missing for victory test")
		return
	ec.hp = 1
	ui._unhandled_input(_key(KEY_1))
	_manager.handle_world_click(_enemy_cell())
	_expect(_manager.session == null, "lethal hit should end the encounter")
	# The encounter-ending blow must still launch the "-2" time-cost
	# sprite group — the resolver flips the session before
	# _consume_action_time runs, so this guards the post-teardown
	# spawn path.
	var time_costs := 0
	var textured := 0
	if _manager.vfx != null:
		for child in _manager.vfx.get_children():
			if child.name == &"TimeCost":
				time_costs += 1
				for node in child.find_children("*", "Sprite2D", true, false):
					if (node as Sprite2D).texture != null:
						textured += 1
	_expect(time_costs > 0, "lethal hit should spawn the time-cost sprite")
	_expect(textured >= 4, "time-cost glyphs should have textures")
	_expect(not ui._toolbar.visible, "hotbar should hide after victory")
	_expect(not ui.is_combat_visible(), "combat UI should hide")
