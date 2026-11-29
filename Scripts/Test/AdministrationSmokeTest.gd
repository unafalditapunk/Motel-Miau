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

	# --- V toggles the blueprint view inside admin mode ---
	_editor._unhandled_input(_key(KEY_V))
	_expect(_editor.admin_blueprint, "V did not enable blueprint view")
	_editor._unhandled_input(_key(KEY_V))
	_expect(not _editor.admin_blueprint, "V did not restore room view")

	# --- Q returns to normal Creation Mode ---
	_editor._unhandled_input(_key(KEY_Q))
	_expect(not _editor.admin_active, "Q did not leave administration mode")
	_expect(_editor.active, "Q exited creation mode entirely")
	_expect(_editor.tool == FloorEditor.Tool.NONE, "tool survived admin exit")

func _report() -> void:
	if _failures.is_empty():
		print("ADMINISTRATION_SMOKE: OK")
	else:
		for failure in _failures:
			printerr("ADMINISTRATION_SMOKE FAIL: " + failure)
		printerr("ADMINISTRATION_SMOKE: %d failure(s)" % _failures.size())
