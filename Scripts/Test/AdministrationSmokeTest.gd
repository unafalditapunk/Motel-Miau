extends SceneTree

## Smoke test for Administration Mode (FloorEditor sub-state): E enters
## it from Creation Mode, H/E arm the ally/enemy battle-cell tools,
## LMB toggles room-local marks on the room's FloorRoomSpec through
## FloorManager (persisted into layout.json), and Q returns to normal
## Creation Mode. Boots the real WorldBootstrap like
## CreationModeSmokeTest; saves redirect to a scratch dir.

const SCRATCH_ROOT := "user://smoke_admin_saves"

var _frames := 0
var _failures: Array[String] = []
var _world: WorldBootstrap
var _editor: FloorEditor
var _controller: BlockPlacementController
var _floor_manager: FloorManager
var _room_world: RoomWorld

func _initialize() -> void:
	FloorSaveSystem.save_root = SCRATCH_ROOT
	_remove_dir_contents(SCRATCH_ROOT)
	_world = load("res://Scenes/World/WorldBootstrap.tscn").instantiate()
	# Same boot path as Main.gd: the Motel floor must be active for
	# FloorManager battle-cell APIs to have a floor to edit.
	_world.startup_floor_id = &"motel"
	root.add_child(_world)

func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 2:
		_world.room_world.room_slide_duration = 0.0
		_room_world = _world.room_world
		_editor = _room_world.get_node_or_null("FloorEditor") as FloorEditor
		_controller = _world.get_node_or_null("BlockPlacementController") as BlockPlacementController
		_floor_manager = _world.floor_manager
	if _frames < 8:
		return false
	_run_checks()
	_report()
	quit()
	return true

func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)

func _remove_dir_contents(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for file_name in dir.get_files():
		dir.remove(file_name)
	for sub in dir.get_directories():
		_remove_dir_contents(path.path_join(sub))
		DirAccess.remove_absolute(path.path_join(sub))

func _key(keycode: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = true
	return event

func _mouse(button: MouseButton, pressed: bool) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.pressed = pressed
	return event

## Moves the cursor override onto a cell without clicking — the
## editor's _process picks it up as cursor_cell/cursor_cell_valid.
func _hover_cell(cell: Vector2i) -> void:
	_editor.cursor_override = cell
	_editor.cursor_override_valid = true
	_editor._process(0.0)

## Simulates an LMB click (press+release on the same cell) through the
## cursor override — headless has no real mouse position.
func _click_cell(cell: Vector2i) -> void:
	_editor.cursor_override = cell
	_editor.cursor_override_valid = true
	_editor._process(0.0)
	_editor._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, true))
	_editor._process(0.0)
	_editor._unhandled_input(_mouse(MOUSE_BUTTON_LEFT, false))
	_editor.cursor_override_valid = false

func _enter_creation() -> void:
	_controller._unhandled_input(_key(KEY_E))
	_editor._unhandled_input(_key(KEY_F))

func _player_room() -> Room:
	return _world.player.room

func _spec_for(room: Room) -> FloorRoomSpec:
	return _floor_manager.active_floor.find_room_spec(room.room_coordinates)

func _run_checks() -> void:
	_expect(_editor != null and _controller != null \
		and _floor_manager != null and _room_world != null,
		"world refs missing")
	if _editor == null or _floor_manager == null or _room_world == null:
		return
	var player := _world.player
	_expect(player != null and player.room != null, "player room missing")
	if player == null or player.room == null:
		return
	var room := player.room
	# An interior world cell well inside the room footprint.
	var world_cell := room.cell_origin + Vector2i(3, 3)
	var local_cell := room.local_cell_coordinates(world_cell)

	# --- Build -> Creation -> Administration ---
	_enter_creation()
	_expect(_editor.active, "creation mode did not activate")
	_editor._unhandled_input(_key(KEY_E))
	_expect(_editor.admin_active, "E did not enter administration mode")
	_expect(_editor.visible, "editor overlay hidden in administration mode")
	# Rooms must stay visible (no blueprint hiding) in admin mode.
	var room_child: CanvasItem = null
	for child in room.get_children():
		if child is CanvasItem and child.name == &"TileLayer":
			room_child = child
	if room_child == null:
		for child in room.get_children():
			if child is CanvasItem:
				room_child = child
				break
	_expect(room_child != null and room_child.visible,
		"room contents hidden in administration mode")

	# --- Tool toggles ---
	_editor._unhandled_input(_key(KEY_H))
	_expect(_editor.tool == FloorEditor.Tool.BATTLE_ALLY, "H did not arm ally tool")
	_editor._unhandled_input(_key(KEY_E))
	_expect(_editor.tool == FloorEditor.Tool.BATTLE_ENEMY, "E did not arm enemy tool")
	_editor._unhandled_input(_key(KEY_H))
	_expect(_editor.tool == FloorEditor.Tool.BATTLE_ALLY, "H did not switch back to ally tool")
	_editor._unhandled_input(_key(KEY_H))
	_expect(_editor.tool == FloorEditor.Tool.NONE, "H did not toggle the tool off")

	# --- Ally cell place/remove ---
	_editor._unhandled_input(_key(KEY_H))
	_click_cell(world_cell)
	var spec := _spec_for(room)
	_expect(spec != null, "no floor spec for player room")
	if spec == null:
		return
	_expect(spec.ally_cells.has(local_cell),
		"ally cell not stored on spec: %s" % str(spec.ally_cells))
	_expect(spec.enemy_cells.is_empty(), "enemy_cells unexpectedly populated")
	# Toggle off.
	_click_cell(world_cell)
	_expect(not spec.ally_cells.has(local_cell), "ally cell not removed on second click")
	# Place for real (persistence check needs a mark in the file).
	_click_cell(world_cell)
	_expect(spec.ally_cells.has(local_cell), "ally cell not re-placed")

	# --- Enemy cell place ---
	_editor._unhandled_input(_key(KEY_E))
	_click_cell(world_cell + Vector2i(1, 0))
	var enemy_local := room.local_cell_coordinates(world_cell + Vector2i(1, 0))
	_expect(spec.enemy_cells.has(enemy_local),
		"enemy cell not stored on spec: %s" % str(spec.enemy_cells))

	# --- Refusals: outside every room ---
	var outside := Vector2i(-500, -500)
	_expect(not bool(_floor_manager.can_edit_battle_cell(outside,
		FloorManager.BATTLE_TEAM_ALLY).get("allowed", false)),
		"battle cell outside rooms allowed")
	_expect(not _floor_manager.toggle_battle_cell(outside,
		FloorManager.BATTLE_TEAM_ALLY), "toggle outside rooms succeeded")

	# --- Persistence: layout.json carries the marks ---
	var layout := FloorSaveSystem.load_layout(_floor_manager.active_floor.floor_id)
	var found := false
	for entry in layout.get("rooms", []):
		if entry is Dictionary \
				and FloorManager._layout_vec2i(entry.get("room_id")) == room.room_coordinates:
			found = true
			var allies: Array = entry.get("ally_cells", [])
			var enemies: Array = entry.get("enemy_cells", [])
			# JSON round-trips ints as floats — compare components.
			_expect(allies.any(func(c): return c is Array and c.size() == 2 \
					and int(c[0]) == local_cell.x and int(c[1]) == local_cell.y),
				"layout.json missing ally cell: %s" % str(allies))
			_expect(enemies.any(func(c): return c is Array and c.size() == 2 \
					and int(c[0]) == enemy_local.x and int(c[1]) == enemy_local.y),
				"layout.json missing enemy cell: %s" % str(enemies))
	_expect(found, "player room spec missing from layout.json")

	# --- Enemy catalogue (R) + hostile room flag ---
	# R opens the catalogue for the room under the cursor; the room
	# panel's admin rows appear on click and drive spec.hostile.
	_hover_cell(world_cell)
	_editor._unhandled_input(_key(KEY_R))
	_expect(_editor._enemy_panel_is_open(), "R did not open the enemy catalogue")
	var slime_spin: SpinBox = _editor._enemy_spins.get(EnemyCatalog.SLIME)
	_expect(slime_spin != null, "no slime row in the enemy catalogue")
	if slime_spin != null:
		slime_spin.value = 2
	_editor._on_enemy_panel_apply()
	_expect(spec.enemy_spawns.any(func(e): return e is Dictionary \
			and str((e as Dictionary).get("enemy", "")) == "slime" \
			and int((e as Dictionary).get("count", 0)) == 2),
		"enemy_spawns not saved on spec: %s" % str(spec.enemy_spawns))
	_editor._close_enemy_panel()
	# Disarm the enemy-cell tool so the next click inspects the room
	# instead of toggling a battle mark.
	_editor._unhandled_input(_key(KEY_E))
	_expect(_editor.tool == FloorEditor.Tool.NONE, "enemy tool did not disarm")
	# Click the room -> inspector opens with the admin-only rows.
	_click_cell(world_cell)
	_expect(_editor._room_panel_is_open(), "room panel did not open")
	_expect(_editor._room_panel_hostile.visible,
		"hostile row hidden while admin mode is active")
	_editor._room_panel_hostile.button_pressed = true
	_expect(spec.hostile, "hostile flag not set on spec")
	_editor._close_room_panel()
	# Persistence round-trip: layout.json carries both new fields.
	layout = FloorSaveSystem.load_layout(_floor_manager.active_floor.floor_id)
	found = false
	for entry in layout.get("rooms", []):
		if entry is Dictionary \
				and FloorManager._layout_vec2i(entry.get("room_id")) == room.room_coordinates:
			found = true
			_expect(bool(entry.get("hostile", false)),
				"layout.json missing hostile flag")
			var spawns: Array = entry.get("enemy_spawns", [])
			_expect(spawns.any(func(e): return e is Dictionary \
					and str((e as Dictionary).get("enemy", "")) == "slime" \
					and int((e as Dictionary).get("count", 0)) == 2),
				"layout.json missing enemy_spawns: %s" % str(spawns))
	_expect(found, "player room spec missing from layout.json (hostile pass)")

	# --- V toggles the blueprint view inside admin mode ---
	_editor._unhandled_input(_key(KEY_V))
	_expect(_editor.admin_blueprint, "V did not enable blueprint view")
	_editor._unhandled_input(_key(KEY_V))
	_expect(not _editor.admin_blueprint, "V did not restore room view")

	# --- Spawn director (editor still active: spawning proceeds, the
	# hostile check stays modal-blocked until creation mode exits) ---
	var combat := _world.combat_manager
	_expect(combat != null, "combat manager missing")
	if combat == null:
		return
	# enemy_spawns count = MAX LIVE population per enemy id — the
	# director keeps refilling after kills. The prototype slime
	# counts toward the slime cap (its "" id maps to slime), so the
	# slime target is max(base, cap), not base + cap.
	var slime_base := combat._alive_count_in_room(room, EnemyCatalog.SLIME)
	var crawler_base := combat._alive_count_in_room(room, EnemyCatalog.CRAWLER)
	_floor_manager.set_room_enemy_spawns(room.room_coordinates, [
		{"enemy": "slime", "count": 2},
		{"enemy": "crawler", "count": 1}])
	var slime_target := maxi(slime_base, 2)
	var crawler_target := maxi(crawler_base, 1)
	# One-entry-per-room-per-wave: each wave queues AT MOST ONE spawn
	# for this room — a random under-filled entry when several
	# qualify — so the room seeds gradually with a mix of types.
	# Drive waves until both populations reach their caps; the
	# per-wave delta must never exceed one enemy.
	var waves := 0
	while (combat._alive_count_in_room(room, EnemyCatalog.SLIME) < slime_target
			or combat._alive_count_in_room(room, EnemyCatalog.CRAWLER) < crawler_target) \
			and waves < 30:
		var before := combat._alive_count_in_room(room, EnemyCatalog.SLIME) \
			+ combat._alive_count_in_room(room, EnemyCatalog.CRAWLER)
		combat._update_enemy_spawns(CombatManager.SPAWN_INTERVAL + 0.1)
		var after := combat._alive_count_in_room(room, EnemyCatalog.SLIME) \
			+ combat._alive_count_in_room(room, EnemyCatalog.CRAWLER)
		_expect(after - before <= 1,
			"wave %d spawned %d enemies at once" % [waves, after - before])
		waves += 1
	_expect(waves < 30, "director never reached both population caps")
	_expect(combat._alive_count_in_room(room, EnemyCatalog.SLIME) == slime_target \
			and combat._alive_count_in_room(room, EnemyCatalog.CRAWLER) == crawler_target,
		"population caps not reached: slime=%d crawler=%d" % [
			combat._alive_count_in_room(room, EnemyCatalog.SLIME),
			combat._alive_count_in_room(room, EnemyCatalog.CRAWLER)])
	# Caps reached — further waves spawn nothing.
	combat._update_enemy_spawns(CombatManager.SPAWN_INTERVAL + 0.1)
	combat._update_enemy_spawns(0.016)
	_expect(combat._alive_count_in_room(room, EnemyCatalog.SLIME) == slime_target \
			and combat._alive_count_in_room(room, EnemyCatalog.CRAWLER) == crawler_target,
		"director spawned past the population caps")
	# A kill reopens the entry — the next wave refills toward the cap.
	var slime_foe: CombatEnemy = null
	for foe in combat.enemies:
		if is_instance_valid(foe) and foe.room == room \
				and combat._foe_catalog_id(foe) == EnemyCatalog.SLIME \
				and not foe.death_pending:
			slime_foe = foe
			break
	_expect(slime_foe != null, "no slime to kill for the refill check")
	if slime_foe != null:
		combat._roster_remove(slime_foe)
		combat.enemies.erase(slime_foe)
		slime_foe.queue_free()
		combat._mark_enemies_dirty()
		_expect(combat._alive_count_in_room(room, EnemyCatalog.SLIME) \
				== slime_target - 1,
			"slime count did not drop after the kill")
		combat._update_enemy_spawns(CombatManager.SPAWN_INTERVAL + 0.1)
		_expect(combat._alive_count_in_room(room, EnemyCatalog.SLIME) \
				== slime_target,
			"director did not refill the killed slime")
		_expect(combat._alive_count_in_room(room, EnemyCatalog.CRAWLER) \
				== crawler_target,
			"refill wave spawned an over-cap crawler")
	var crawler: CombatEnemy = null
	for foe in combat.enemies:
		if is_instance_valid(foe) and foe.enemy_id == EnemyCatalog.CRAWLER:
			crawler = foe
	_expect(crawler != null and crawler.display_name == "Crawler" \
			and crawler.max_hp == EnemyCatalog.hp(EnemyCatalog.CRAWLER),
		"crawler fields wrong: %s" % str(crawler))

	# --- Q returns to normal Creation Mode, then exits it entirely ---
	_editor._unhandled_input(_key(KEY_Q))
	_expect(not _editor.admin_active, "Q did not leave administration mode")
	_expect(_editor.active, "Q exited creation mode entirely")
	_expect(_editor.tool == FloorEditor.Tool.NONE, "tool survived admin exit")
	_editor._unhandled_input(_key(KEY_Q))
	_expect(not _editor.active, "Q did not exit creation mode")
	# Build Mode (construction_mode) is still ON here — hostile rooms
	# must aggro anyway; only real modals block the auto-start.
	_expect(_controller.construction_mode,
		"construction mode unexpectedly off")
	# Hostile auto-start is entry-only: this visit was already
	# evaluated (the spec turned hostile mid-visit), so simulate a
	# fresh entry by clearing the room tracker — hostile spec + live
	# foes inside -> auto encounter, no E.
	combat._last_player_room = null
	combat._hostile_pending_room = null
	combat._update_hostile_trigger()
	_expect(combat.session != null \
			and combat.session.state == CombatSession.State.ACTIVE,
		"hostile room did not auto-start combat")
	# The battle closes Build Mode; CombatManager.any_active is the
	# lock every mode/panel checks to refuse entry during the fight.
	_expect(not _controller.construction_mode,
		"battle did not close build mode")
	_expect(CombatManager.any_active(self),
		"any_active lock missing during combat")

	# --- Battle visibility: only combatants stay visible ---
	# A foe spawned AFTER the session snapshot joins the room but
	# never the fight — the room is revealed, so only the battle
	# gate can hide it.
	var fighter: CombatEnemy = null
	for foe in combat._combat_enemies:
		if is_instance_valid(foe):
			fighter = foe
			break
	_expect(fighter != null, "no combat foe to compare visibility")
	var extra_local := combat._pick_spawn_cell(room)
	var extra := combat.spawn_enemy_at(room, extra_local) \
		if extra_local.x >= 0 else null
	_expect(extra != null, "mid-battle spawn for visibility check failed")
	if fighter != null and extra != null:
		combat._update_enemy_room_visuals()
		_expect(fighter.visible,
			"combat foe hidden during battle")
		_expect(not extra.visible,
			"non-combat foe visible during battle")
		# Teardown restores the reveal rule — the bystander reappears.
		combat.session.end_encounter()
		combat._update_enemy_room_visuals()
		_expect(extra.visible,
			"non-combat foe did not reappear after battle")

func _report() -> void:
	if _failures.is_empty():
		print("ADMINISTRATION_SMOKE: OK")
	else:
		for failure in _failures:
			printerr("ADMINISTRATION_SMOKE FAIL: " + failure)
		printerr("ADMINISTRATION_SMOKE: %d failure(s)" % _failures.size())
