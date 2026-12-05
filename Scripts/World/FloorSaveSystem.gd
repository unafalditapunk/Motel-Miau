class_name FloorSaveSystem
extends RefCounted

## Floor-level persistence. Each floor gets its own directory
## (user://floors/<floor_id>/ by default) containing:
##   floor.json             — this manifest (version, floor_id, metadata)
##   room_*.json            — standard RoomSaveSystem room states
##   connections.json       — standard RoomSaveSystem connection graph
##   player_state.json      — standard RoomSaveSystem player position
##
## Room serialization is NOT duplicated here: FloorManager/RoomWorld
## point RoomSaveSystem.save_dir at the floor directory while saving or
## loading, so every existing room/connections/player code path is
## reused unchanged. This class only owns the directory layout and the
## floor manifest, which acts as the commit marker and compatibility
## gate for the whole floor save.
##
## save_root is a static var (not const) so tests can redirect floor
## saves to a scratch directory; gameplay never changes it.

static var save_root := "user://floors"
const MANIFEST_NAME := "floor.json"
const LAYOUT_NAME := "layout.json"
const FLOOR_DEF_NAME := "floor_def.json"
const VERSION := 1

# ------------------------------------------------------------------
# Paths
# ------------------------------------------------------------------

## Directory holding one floor's saves, or "" when the floor id cannot
## be used as a single path segment.
static func floor_dir(floor_id: StringName) -> String:
	var id := _sanitize_floor_id(floor_id)
	if id.is_empty():
		return ""
	return save_root.path_join(id)

static func manifest_path(floor_id: StringName) -> String:
	var dir := floor_dir(floor_id)
	return "" if dir.is_empty() else dir.path_join(MANIFEST_NAME)

static func layout_path(floor_id: StringName) -> String:
	var dir := floor_dir(floor_id)
	return "" if dir.is_empty() else dir.path_join(LAYOUT_NAME)

static func floor_def_path(floor_id: StringName) -> String:
	var dir := floor_dir(floor_id)
	return "" if dir.is_empty() else dir.path_join(FLOOR_DEF_NAME)

## Rejects ids that are empty, dot-relative, or contain characters that
## are unsafe in directory names.
static func _sanitize_floor_id(floor_id: StringName) -> String:
	var id := String(floor_id)
	if id.is_empty() or id.begins_with("."):
		return ""
	for index in id.length():
		var code := id.unicode_at(index)
		# Control chars plus / \ : * ? " < > | — the Windows-hostile set.
		if code < 32 or code == 47 or code == 92 or code == 58 or code == 42 or code == 63 or code == 34 or code == 60 or code == 62 or code == 124:
			return ""
	return id

# ------------------------------------------------------------------
# Manifest
# ------------------------------------------------------------------

## Writes floor.json for the floor. Called by FloorManager only after
## every room/connection/player file for the floor has been written
## successfully, so a valid manifest means the save set is complete.
static func save_manifest(floor_def: Floor) -> Error:
	if floor_def == null:
		push_error("FloorSaveSystem.save_manifest requires a Floor.")
		return ERR_INVALID_PARAMETER
	var dir := floor_dir(floor_def.floor_id)
	if dir.is_empty():
		push_error("FloorSaveSystem: floor id '%s' cannot be used as a save directory." % floor_def.floor_id)
		return ERR_INVALID_PARAMETER
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		push_error("FloorSaveSystem could not create floor save dir '%s'." % dir)
		return ERR_CANT_CREATE
	var path := dir.path_join(MANIFEST_NAME)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("FloorSaveSystem could not open '%s': %s" % [path, error_string(FileAccess.get_open_error())])
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify({
		"version": VERSION,
		"floor_save": true,
		"floor_id": String(floor_def.floor_id),
		"display_name": floor_def.display_name,
		"metadata": floor_def.metadata,
		"saved_at": Time.get_unix_time_from_system(),
	}, "\t"))
	file.close()
	return OK

## Inspects a floor's saved data without touching the world.
## Returns {"status", "data", "reasons"} where status is:
##   "none"    — no manifest; the floor has never been saved
##   "ok"      — manifest is valid and belongs to this floor
##   "corrupt" — a manifest exists but is unreadable, wrong version,
##               belongs to a different floor, or is not a floor save
## A corrupt manifest must never be silently overwritten: callers
## abort the operation and preserve existing data.
static func check_save(floor_id: StringName) -> Dictionary:
	var result := {"status": "none", "data": {}, "reasons": []}
	var path := manifest_path(floor_id)
	if path.is_empty():
		result["status"] = "corrupt"
		result["reasons"] = ["floor id cannot be used as a save directory"]
		return result
	if not FileAccess.file_exists(path):
		return result
	var reasons: Array[String] = []
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		reasons.append("cannot open manifest: %s" % error_string(FileAccess.get_open_error()))
		result["status"] = "corrupt"
		result["reasons"] = reasons
		return result
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if not (parsed is Dictionary):
		reasons.append("manifest is not valid JSON")
	else:
		var data: Dictionary = parsed
		var version: Variant = data.get("version")
		if not _is_int_like(version) or int(version) != VERSION:
			reasons.append("unsupported manifest version (expected %d)" % VERSION)
		if data.get("floor_save") != true:
			reasons.append("file is not a floor save manifest")
		var saved_id := str(data.get("floor_id", ""))
		if saved_id != String(floor_id):
			reasons.append("manifest belongs to floor '%s', not '%s'" % [saved_id, floor_id])
		if reasons.is_empty():
			result["status"] = "ok"
			result["data"] = data
	if not reasons.is_empty():
		result["status"] = "corrupt"
		result["reasons"] = reasons
	return result

## True when the floor has a valid saved state (manifest present and
## compatible). Corrupt saves report false here; use check_save() to
## distinguish "never saved" from "corrupt".
static func has_save(floor_id: StringName) -> bool:
	return String(check_save(floor_id)["status"]) == "ok"

static func _is_int_like(value: Variant) -> bool:
	return (value is int or value is float) and float(value) == floorf(float(value))

# ------------------------------------------------------------------
# Layout overrides (user-created floor edits)
# ------------------------------------------------------------------
##
## Floor definitions ship as res:// .tres resources which must never be
## modified at runtime. Creation Mode edits are persisted separately as
## layout.json inside the floor's user:// save directory; FloorManager
## applies it over the resource specs whenever the floor loads.
##
## The file stores room SPECS only (id, global origin, size, optional
## RoomDefinition path, floor colors). Room contents keep using the
## standard room_*.json files — this is a definition overlay, not a
## second serializer.

## The layout override as a Dictionary (same shape load_layout
## returns): room specs plus entry/spawn. save_layout() writes this;
## the multiplayer snapshot path sends it over the wire instead.
static func layout_data(floor_def: Floor) -> Dictionary:
	var entries: Array = []
	for spec in floor_def.rooms:
		if spec == null:
			continue
		entries.append(spec_to_layout_entry(spec))
	return {
		"version": VERSION,
		"floor_save": true,
		"floor_id": String(floor_def.floor_id),
		"entry_room_id": [floor_def.entry_room_id.x, floor_def.entry_room_id.y],
		"spawn_position": [floor_def.spawn_position.x, floor_def.spawn_position.y],
		"spawn_points": _cell_array_to_arrays(floor_def.spawn_points),
		"portals": portal_array_to_dicts(floor_def.portals),
		"rooms": entries,
	}

## One room spec as a layout-entry Dictionary — the same shape
## layout_data() emits per room and load_layout() returns per entry.
## Used by save_layout, WorldSnapshot, and the multiplayer structural
## ops protocol (room create requests carry this shape).
static func spec_to_layout_entry(spec: FloorRoomSpec) -> Dictionary:
	var entry := {
		"room_id": [spec.room_id.x, spec.room_id.y],
		"global_origin": [spec.global_origin.x, spec.global_origin.y],
		"size": [spec.size.x, spec.size.y],
		"definition": spec.room_definition.resource_path if spec.room_definition != null else "",
		"floor_colors": [],
		"show_from_outside": spec.show_from_outside,
		"show_outside": spec.show_outside,
		"scatter_ground": spec.scatter_ground,
		"ally_cells": _cell_array_to_arrays(spec.ally_cells),
		"enemy_cells": _cell_array_to_arrays(spec.enemy_cells),
		"hostile": spec.hostile,
		"enemy_spawns": spec.enemy_spawns.duplicate(true),
		"light_type": spec.light_type,
	}
	for color in spec.floor_colors:
		entry["floor_colors"].append(color.to_html())
	if not spec.shape_sections.is_empty():
		var sections: Array = []
		for section in spec.shape_sections:
			sections.append([section.position.x, section.position.y, section.size.x, section.size.y])
		entry["sections"] = sections
	return entry

## Writes the floor's current room specs as its layout override.
static func save_layout(floor_def: Floor) -> Error:
	if floor_def == null:
		push_error("FloorSaveSystem.save_layout requires a Floor.")
		return ERR_INVALID_PARAMETER
	var dir := floor_dir(floor_def.floor_id)
	if dir.is_empty():
		push_error("FloorSaveSystem: floor id '%s' cannot be used as a save directory." % floor_def.floor_id)
		return ERR_INVALID_PARAMETER
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		push_error("FloorSaveSystem could not create floor save dir '%s'." % dir)
		return ERR_CANT_CREATE
	var path := dir.path_join(LAYOUT_NAME)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("FloorSaveSystem could not open '%s': %s" % [path, error_string(FileAccess.get_open_error())])
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(layout_data(floor_def), "\t"))
	file.close()
	return OK

## Reads the floor's layout override. Returns {"rooms": [...]} with raw
## entry dictionaries, or {} when no override exists. A missing or
## invalid file is reported with push_warning and treated as "no
## override" — it never blocks floor loading and is never deleted.
static func load_layout(floor_id: StringName) -> Dictionary:
	var path := layout_path(floor_id)
	if path.is_empty() or not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_warning("FloorSaveSystem could not open layout '%s': %s" % [path, error_string(FileAccess.get_open_error())])
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if not (parsed is Dictionary):
		push_warning("FloorSaveSystem layout '%s' is not valid JSON; ignoring." % path)
		return {}
	var data: Dictionary = parsed
	if data.get("floor_id") != String(floor_id):
		push_warning("FloorSaveSystem layout '%s' belongs to floor '%s', not '%s'; ignoring." % [
			path, str(data.get("floor_id", "")), floor_id])
		return {}
	var entries: Variant = data.get("rooms")
	if not (entries is Array):
		push_warning("FloorSaveSystem layout '%s' has no rooms array; ignoring." % path)
		return {}
	return {
		"rooms": entries,
		"entry_room_id": data.get("entry_room_id"),
		"spawn_position": data.get("spawn_position"),
		"spawn_points": data.get("spawn_points"),
		"portals": data.get("portals"),
	}

# ------------------------------------------------------------------
# Floor definitions (user-created floors)
# ------------------------------------------------------------------
##
## Shipped floors are res:// .tres resources that must never be written
## at runtime. Floors created through FloorManager.create_floor() keep
## their full definition in user://floors/<id>/floor_def.json instead —
## self-contained (specs, entry/spawn, connections, metadata) so a
## created floor survives restarts without any res:// change. The file
## reuses the layout.json spec shape plus floor-level fields.

## The floor_def.json payload as a Dictionary (layout_data plus
## floor-level fields) without touching disk. Used by
## save_floor_definition and by WorldSnapshot, which ships the same
## format to clients so they can register floors the server created.
static func floor_definition_data(floor_def: Floor) -> Dictionary:
	var data := layout_data(floor_def)
	data["display_name"] = floor_def.display_name
	data["auto_connect_adjacent"] = floor_def.auto_connect_adjacent
	data["metadata"] = floor_def.metadata
	var connections: Array = []
	for connection in floor_def.connections:
		if connection != null:
			connections.append(connection_to_dict(connection))
	data["connections"] = connections
	return data

## Writes the floor's complete definition. Returns the write Error.
static func save_floor_definition(floor_def: Floor) -> Error:
	if floor_def == null:
		push_error("FloorSaveSystem.save_floor_definition requires a Floor.")
		return ERR_INVALID_PARAMETER
	var dir := floor_dir(floor_def.floor_id)
	if dir.is_empty():
		push_error("FloorSaveSystem: floor id '%s' cannot be used as a save directory." % floor_def.floor_id)
		return ERR_INVALID_PARAMETER
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		push_error("FloorSaveSystem could not create floor save dir '%s'." % dir)
		return ERR_CANT_CREATE
	var path := dir.path_join(FLOOR_DEF_NAME)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("FloorSaveSystem could not open '%s': %s" % [path, error_string(FileAccess.get_open_error())])
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(floor_definition_data(floor_def), "\t"))
	file.close()
	return OK

## Loads every stored floor definition under save_root. Returns an
## Array of raw Dictionaries (the parsed floor_def.json contents,
## including "floor_id"); FloorManager turns them into Floor
## resources. Unreadable or malformed files are skipped with a
## warning — a bad definition never blocks boot.
static func load_floor_definitions() -> Array:
	var defs: Array = []
	var root := DirAccess.open(save_root)
	if root == null:
		return defs
	for dir_name in root.get_directories():
		var path := save_root.path_join(dir_name).path_join(FLOOR_DEF_NAME)
		if not FileAccess.file_exists(path):
			continue
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null:
			push_warning("FloorSaveSystem could not open floor definition '%s': %s" % [
				path, error_string(FileAccess.get_open_error())])
			continue
		var parsed: Variant = JSON.parse_string(file.get_as_text())
		file.close()
		if parsed is Dictionary and (parsed as Dictionary).get("floor_id") != null:
			defs.append(parsed)
		else:
			push_warning("FloorSaveSystem floor definition '%s' is not valid JSON; ignoring." % path)
	return defs

## Removes a floor's entire save directory (manifest, layout,
## definition, room states, connections, player state). Returns OK
## when nothing existed. Used by FloorManager.delete_floor after the
## floor has been unregistered.
static func delete_floor_save(floor_id: StringName) -> Error:
	var dir := floor_dir(floor_id)
	if dir.is_empty():
		return ERR_INVALID_PARAMETER
	if not DirAccess.dir_exists_absolute(dir):
		return OK
	return _remove_dir_recursive(dir)

static func _remove_dir_recursive(path: String) -> Error:
	var dir := DirAccess.open(path)
	if dir == null:
		return DirAccess.get_open_error()
	for file_name in dir.get_files():
		var error := DirAccess.remove_absolute(path.path_join(file_name))
		if error != OK:
			return error
	for sub in dir.get_directories():
		var error := _remove_dir_recursive(path.path_join(sub))
		if error != OK:
			return error
	# remove_absolute also removes empty directories.
	return DirAccess.remove_absolute(path)

# ------------------------------------------------------------------
# RoomConnection serialization (floor definitions only)
# ------------------------------------------------------------------

static func connection_to_dict(connection: RoomConnection) -> Dictionary:
	return {
		"connection_id": String(connection.connection_id),
		"type": RoomConnection.type_key(connection.connection_type),
		"source_room_id": [connection.source_room_id.x, connection.source_room_id.y],
		"destination_room_id": [connection.destination_room_id.x, connection.destination_room_id.y],
		"source_cells": _cell_array_to_arrays(connection.source_cells),
		"destination_cells": _cell_array_to_arrays(connection.destination_cells),
		"interactive": connection.interactive,
		"bidirectional": connection.bidirectional,
		"marker_texture": connection.marker_texture.resource_path if connection.marker_texture != null else "",
	}

static func connection_from_dict(data: Variant) -> RoomConnection:
	if not (data is Dictionary):
		return null
	var dict: Dictionary = data
	var connection := RoomConnection.new()
	connection.connection_id = StringName(str(dict.get("connection_id", "")))
	connection.connection_type = RoomConnection.type_from_key(str(dict.get("type", "door"))) as RoomConnection.ConnectionType
	connection.source_room_id = _dict_vec2i(dict.get("source_room_id"))
	connection.destination_room_id = _dict_vec2i(dict.get("destination_room_id"))
	connection.source_cells = _dict_cell_array(dict.get("source_cells"))
	connection.destination_cells = _dict_cell_array(dict.get("destination_cells"))
	connection.interactive = bool(dict.get("interactive", false))
	connection.bidirectional = bool(dict.get("bidirectional", true))
	var texture_path := str(dict.get("marker_texture", ""))
	if not texture_path.is_empty() and ResourceLoader.exists(texture_path):
		connection.marker_texture = ResourceLoader.load(texture_path) as Texture2D
	return connection

# ------------------------------------------------------------------
# Floor portals
# ------------------------------------------------------------------
##
## Portals serialize inside layout_data (and therefore floor_def.json
## and world snapshots) as {"id", "room_id", "cell", "dest"} entries —
## one authoritative representation shared by disk and network, same
## convention as spawn_points.

static func portal_to_dict(portal: FloorPortal) -> Dictionary:
	if portal == null:
		return {}
	var dict := {
		"id": String(portal.portal_id),
		"room_id": [portal.room_id.x, portal.room_id.y],
		"cell": [portal.world_cell.x, portal.world_cell.y],
		"dest": String(portal.destination_floor_id),
	}
	if portal.has_destination_cell():
		dict["dest_cell"] = [portal.destination_world_cell.x,
			portal.destination_world_cell.y]
	return dict

static func portal_array_to_dicts(portals: Array) -> Array:
	var entries: Array = []
	for portal in portals:
		if portal != null:
			entries.append(portal_to_dict(portal))
	return entries

## Rebuilds a FloorPortal from one serialized entry, or null when the
## entry is unusable — malformed portal data is skipped by the caller,
## never fatal to the floor.
static func portal_from_dict(data: Variant) -> FloorPortal:
	if not (data is Dictionary):
		return null
	var entry: Dictionary = data
	var portal := FloorPortal.new()
	portal.portal_id = StringName(str(entry.get("id", "")))
	portal.room_id = _dict_vec2i(entry.get("room_id"))
	portal.world_cell = _dict_vec2i(entry.get("cell"))
	portal.destination_floor_id = StringName(str(entry.get("dest", "")))
	if entry.has("dest_cell"):
		portal.destination_world_cell = _dict_vec2i(entry.get("dest_cell"))
	if portal.portal_id == &"" or portal.destination_floor_id == &"":
		return null
	return portal

static func _cell_array_to_arrays(cells: Array) -> Array:
	var result: Array = []
	for cell in cells:
		if cell is Vector2i:
			result.append([(cell as Vector2i).x, (cell as Vector2i).y])
	return result

static func _dict_vec2i(value: Variant) -> Vector2i:
	if value is Array and (value as Array).size() >= 2:
		return Vector2i(int(value[0]), int(value[1]))
	return Vector2i.ZERO

static func _dict_cell_array(value: Variant) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	if value is Array:
		for entry in value:
			cells.append(_dict_vec2i(entry))
	return cells
