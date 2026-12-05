class_name RoomVisuals
extends Node

## Visual behavior for a RoomWorld's rooms: neighbor de-emphasis materials
## and transitions, neighborhood visibility, and slide in/out animations.
## Config (deemphasize_neighbors, hide_rooms_outside_neighborhood,
## room_slide_*, neighbor_*, emphasis_transition_duration) is read live
## from the owning RoomWorld so export changes apply immediately.

const NEIGHBOR_DEEMPHASIS_SHADER := preload("res://Shaders/NeighborDeemphasis.gdshader")

## Mood tints for interior light types (multiply on top of sprites).
## Cozy = dim warm baseline, dark = near-black; lamp pools carry the
## actual light. Building rooms never get a material (always bright);
## outdoor rooms follow the sky grade instead.
const ROOM_MOOD := {
	FloorRoomSpec.LightType.COZY: Color(0.45, 0.38, 0.42),
	FloorRoomSpec.LightType.DARK: Color(0.08, 0.07, 0.12),
}
## Lamp furniture → light pool, mirroring the shader's MAX_LAMPS=8.
## radius is world px; color*energy is added per-pixel by falloff².
const LAMP_DEFS := {
	&"luxury_lamp": {"color": Color(1.0, 0.72, 0.38), "radius": 150.0, "energy": 1.0},
	&"garden_lamp": {"color": Color(0.55, 0.85, 0.6), "radius": 130.0, "energy": 0.9},
	&"broken_lamp": {"color": Color(1.0, 0.55, 0.28), "radius": 85.0, "energy": 0.5},
	&"broken_candle_lamp": {"color": Color(1.0, 0.5, 0.22), "radius": 62.0, "energy": 0.38},
}
const MAX_LAMPS := 8

var _room_world: RoomWorld
var _floor_manager: FloorManager
var _room_materials: Dictionary = {}
## room -> last configured light_type; a change re-runs
## _configure_room_mat so slider edits re-tint instantly.
var _room_light_sig: Dictionary = {}
var _emphasis_from: Dictionary = {}
var _emphasis_to: Dictionary = {}
var _emphasis_tween: Tween
var _room_home: Dictionary = {}
var _room_slide: Dictionary = {}
var _marker_nodes: Dictionary = {}
## Rooms currently concealed by a primary room's show_outside=false,
## mapped to their original modulate.a, plus their fade tweens.
var _concealed_rooms: Dictionary = {}
var _conceal_tweens: Dictionary = {}
## Rooms slid out by slide_all_out (floor transitions), kept so
## slide_all_home can restore exactly those on failure — rooms that
## were already hidden by neighborhood rules are never tracked here.
var _bulk_exit_rooms: Dictionary = {}

func _init(room_world: RoomWorld) -> void:
	_room_world = room_world
	if not room_world.room_content_changed.is_connected(_on_room_content_changed):
		room_world.room_content_changed.connect(_on_room_content_changed)

## Records a room's resting screen position for slide animations.
func set_room_home(room: Room, position: Vector2) -> void:
	_room_home[room] = position

## Drops all per-room visual state (materials, home, slide) for a room
## that is being unregistered.
func forget_room(room: Room) -> void:
	_kill_room_slide(room)
	_kill_conceal_tween(room)
	_bulk_exit_rooms.erase(room)
	_concealed_rooms.erase(room)
	_room_materials.erase(room)
	_room_light_sig.erase(room)
	_room_home.erase(room)
	_emphasis_from.erase(room)
	_emphasis_to.erase(room)
	_marker_nodes.erase(room)

## Re-applies emphasis targets instantly (no transition). Used after
## changing the neighbor_* exports at runtime.
func refresh() -> void:
	_kill_emphasis_tween()
	_update_deemphasis_material()
	for room in _room_world.registry.get_rooms():
		apply_emphasis(room)
	_update_neighbor_concealment()

## Whether a room's contents are currently revealed to the local
## player: shown per the neighborhood/show_from_outside rules, not
## faded out by the primary room's show_outside=false concealment,
## and not sliding out. Remote avatars mirror this so a player only
## appears where their room is actually visible.
func is_room_revealed(room: Room) -> bool:
	if room == null or not room.visible:
		return false
	if _concealed_rooms.has(room):
		return false
	var slide: Dictionary = _room_slide.get(room, {})
	return not bool(slide.get("exiting", false))

func apply_emphasis(room: Room) -> void:
	if room == null:
		return
	_update_room_visibility(room)
	_set_room_strength(room, _target_emphasis(room.room_coordinates))

func begin_transition() -> void:
	_kill_emphasis_tween()
	_emphasis_from.clear()
	_emphasis_to.clear()
	for room in _room_world.registry.get_rooms():
		if room == null:
			continue
		_update_room_visibility(room)
		_emphasis_from[room] = _current_emphasis(room)
		_emphasis_to[room] = _target_emphasis(room.room_coordinates)
	if _room_world.emphasis_transition_duration <= 0.0 or not is_inside_tree():
		_apply_emphasis_blend(1.0)
		_update_neighbor_concealment()
		return
	_emphasis_tween = create_tween()
	_emphasis_tween.tween_method(_apply_emphasis_blend, 0.0, 1.0, _room_world.emphasis_transition_duration).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	# Concealment follows the same transition clock: start the fades now
	# so rooms fade together with the emphasis change.
	_update_neighbor_concealment()

func _apply_emphasis_blend(t: float) -> void:
	for room in _emphasis_from:
		var from := float(_emphasis_from[room])
		var to := float(_emphasis_to.get(room, from))
		_set_room_strength(room, lerpf(from, to, t))

func _current_emphasis(room: Room) -> float:
	if room == null or room.deemphasis_material == null:
		return 0.0
	var mat := room.deemphasis_material as ShaderMaterial
	if mat == null:
		return 0.0
	var value: Variant = mat.get_shader_parameter(&"strength")
	return float(value) if value != null else 0.0

func _set_room_strength(room: Room, strength: float) -> void:
	if room == null:
		return
	# Building rooms stay at full brightness always — no material,
	# no neighbor dimming, no grade.
	if _room_light_type(room) == FloorRoomSpec.LightType.BUILDING:
		if _room_materials.has(room):
			room.clear_deemphasis()
			_room_materials.erase(room)
			_room_light_sig.erase(room)
		return
	var mat := _ensure_room_material(room)
	_configure_room_mat(mat, room)
	mat.set_shader_parameter(&"strength", strength)

## The room's FloorRoomSpec.LightType (0 outdoor when no spec/floor).
func _room_light_type(room: Room) -> int:
	var mgr := _floor_mgr()
	if mgr == null or mgr.active_floor == null or room == null:
		return FloorRoomSpec.LightType.OUTDOOR
	var spec := mgr.active_floor.find_room_spec(room.room_coordinates)
	return spec.light_type if spec != null else FloorRoomSpec.LightType.OUTDOOR

func _floor_mgr() -> FloorManager:
	if _floor_manager == null or not is_instance_valid(_floor_manager):
		if is_inside_tree():
			_floor_manager = get_tree().get_first_node_in_group(&"floor_managers") \
				as FloorManager
	return _floor_manager

## Pushes the room's lighting uniforms onto its material: sky_grade
## for outdoor rooms (day/night cycle), mood tint + lamp pools for
## cozy/dark interiors. Re-runs only when the light_type signature
## changed; lamp positions refresh via room_content_changed.
func _configure_room_mat(mat: ShaderMaterial, room: Room) -> void:
	var light_type := _room_light_type(room)
	if _room_light_sig.get(room, -1) == light_type:
		return
	_room_light_sig[room] = light_type
	mat.set_shader_parameter(&"sky_grade",
		1.0 if light_type == FloorRoomSpec.LightType.OUTDOOR else 0.0)
	var mood: Color = ROOM_MOOD.get(light_type, Color(1, 1, 1, 1))
	var has_mood := ROOM_MOOD.has(light_type)
	mat.set_shader_parameter(&"mood_active", 1.0 if has_mood else 0.0)
	mat.set_shader_parameter(&"mood_tint", mood)
	# Lamp pools only exist in mood rooms (cozy/dark) — that's where
	# light sources carry the room. Outdoor rooms follow the sky grade
	# alone; building rooms never reach this code (no material).
	var positions := PackedVector4Array()
	var colors := PackedVector4Array()
	if has_mood and room.block_layer != null:
		for block in room.block_layer.blocks:
			if positions.size() >= MAX_LAMPS:
				break
			var def: Dictionary = LAMP_DEFS.get(block.block_id, {})
			if def.is_empty():
				continue
			var pos := _lamp_world_pos(room, block)
			positions.append(Vector4(pos.x, pos.y, float(def["radius"]), 0.0))
			var tint: Color = def["color"] * float(def["energy"])
			colors.append(Vector4(tint.r, tint.g, tint.b, 0.0))
	positions.resize(MAX_LAMPS)
	colors.resize(MAX_LAMPS)
	mat.set_shader_parameter(&"lamp_pos", positions)
	mat.set_shader_parameter(&"lamp_col", colors)
	mat.set_shader_parameter(&"lamp_count", _count_lamps(room))

func _count_lamps(room: Room) -> int:
	if room.block_layer == null or not ROOM_MOOD.has(_room_light_type(room)):
		return 0
	var count := 0
	for block in room.block_layer.blocks:
		if LAMP_DEFS.has(block.block_id):
			count += 1
	return mini(count, MAX_LAMPS)

## World-px position of a lamp block's glow center — same projection
## the shader's camera unprojection expects.
func _lamp_world_pos(room: Room, block: Block) -> Vector2:
	var cells := block.occupied_cells()
	var center := Vector2(block.grid_position) + Vector2(block.footprint) * 0.5
	if not cells.is_empty():
		var sum := Vector2.ZERO
		for cell in cells:
			sum += Vector2(cell)
		center = sum / cells.size()
	var world_cell := room.cell_origin + Vector2i(center.floor())
	return room.grid.grid_to_screen_position(
		Vector2(world_cell), block.elevation + block.height * 0.5)

## Furniture edits move/add/remove lamps — refresh the pool uniforms
## on every material'd room (cheap; edits are rare).
func _on_room_content_changed() -> void:
	for room in _room_materials.keys():
		if is_instance_valid(room) and is_instance_valid(_room_materials[room]):
			_room_light_sig.erase(room)
			_configure_room_mat(_room_materials[room], room)

## DayNightCycle pushes the CURRENT sky grade (post weather dim/desat)
## plus the camera transform every frame — outdoor rooms multiply
## their sprites by it per pixel; mood rooms ignore it.
func set_sky_grade(top: Color, bottom: Color, screen_height_px: float,
		cam_center: Vector2, cam_zoom: float) -> void:
	# Vibrance fades out as the grade brightens: full color lift in
	# the dark, exactly 1.0 at daylight so outdoor sprites match the
	# always-bright building rooms (which carry no material at all).
	var avg_luma := (top.get_luminance() + bottom.get_luminance()) * 0.5
	var vibrance := clampf(1.0 + (1.0 - avg_luma) * 0.35, 1.0, 1.3)
	for mat in _room_materials.values():
		if is_instance_valid(mat):
			mat.set_shader_parameter(&"grade_top", top)
			mat.set_shader_parameter(&"grade_bottom", bottom)
			mat.set_shader_parameter(&"grade_vibrance", vibrance)
			mat.set_shader_parameter(&"screen_height_px", screen_height_px)
			mat.set_shader_parameter(&"cam_center", cam_center)
			mat.set_shader_parameter(&"cam_zoom", cam_zoom)

func _ensure_room_material(room: Room) -> ShaderMaterial:
	var mat: ShaderMaterial = _room_materials.get(room)
	if mat == null or not is_instance_valid(mat):
		mat = ShaderMaterial.new()
		mat.shader = NEIGHBOR_DEEMPHASIS_SHADER
		_set_deemphasis_params(mat)
		_room_materials[room] = mat
		room.set_deemphasis(mat)
	return mat

func _update_deemphasis_material() -> void:
	for mat in _room_materials.values():
		if is_instance_valid(mat):
			_set_deemphasis_params(mat)

func _set_deemphasis_params(mat: ShaderMaterial) -> void:
	mat.set_shader_parameter(&"saturation", _room_world.neighbor_saturation)
	mat.set_shader_parameter(&"brightness", _room_world.neighbor_brightness)
	mat.set_shader_parameter(&"alpha", _room_world.neighbor_alpha)
	mat.set_shader_parameter(&"blur", _room_world.neighbor_blur)

func _kill_emphasis_tween() -> void:
	if _emphasis_tween != null and is_instance_valid(_emphasis_tween):
		_emphasis_tween.kill()
	_emphasis_tween = null

func _target_emphasis(room_coordinates: Vector2i) -> float:
	if not _room_world.deemphasize_neighbors or room_coordinates == _room_world.primary_room_coordinates:
		return 0.0
	return 1.0

func _update_room_visibility(room: Room) -> void:
	var is_primary := room.room_coordinates == _room_world.primary_room_coordinates
	var is_neighbor := _room_world.neighborhood.is_neighbor(room.room_coordinates)
	# show_from_outside=false keeps the room hidden until the player
	# walks in (it becomes primary); the slide animation still plays.
	var should_show := is_primary or (room.show_from_outside \
		and (is_neighbor or not _room_world.hide_rooms_outside_neighborhood))
	var slide: Dictionary = _room_slide.get(room, {})
	var exiting := bool(slide.get("exiting", false))

	if should_show:
		if exiting:
			_kill_room_slide(room)
			room.position = _room_home.get(room, room.position)
		if not room.visible:
			room.visible = true
			if _room_world.room_slide_duration > 0.0 and is_inside_tree():
				_start_room_slide(room, false)
	elif exiting:
		# A slide-out started before room_slide_duration was zeroed would
		# otherwise keep the room visible forever; cancel it immediately.
		if _room_world.room_slide_duration <= 0.0:
			_kill_room_slide(room)
			if room.visible:
				room.visible = false
	elif room.visible:
		if _room_world.room_slide_duration > 0.0 and is_inside_tree():
			_start_room_slide(room, true)
		else:
			room.visible = false

## Slide distance compensated for sub-1x camera zoom so the drop
## covers the same SCREEN distance in the 0.5x overview — otherwise
## the floor-change animation looks like a small hop instead of the
## rooms dropping in. Zooms >= 1x keep the configured distance.
func _slide_distance() -> float:
	var viewport := get_viewport()
	var camera := viewport.get_camera_2d() if viewport != null else null
	var zoom := camera.zoom.x if camera != null else 1.0
	return _room_world.room_slide_distance / maxf(minf(zoom, 1.0), 0.001)

func _start_room_slide(room: Room, exiting: bool) -> void:
	_kill_room_slide(room)
	var home: Vector2 = _room_home.get(room, room.position)
	var slide_dist := _slide_distance()
	var target := home + Vector2(0.0, slide_dist if exiting else -slide_dist)
	if not exiting:
		room.position = target
	room.is_sliding = true
	var tween := create_tween()
	tween.set_trans(Tween.TRANS_QUAD)
	tween.set_ease(Tween.EASE_OUT if not exiting else Tween.EASE_IN)
	tween.tween_property(room, "position", home if not exiting else target, _room_world.room_slide_duration)
	tween.finished.connect(_on_room_slide_finished.bind(room))
	_room_slide[room] = {"tween": tween, "exiting": exiting}

func _on_room_slide_finished(room: Room) -> void:
	if not is_instance_valid(room):
		for key in _room_slide.keys():
			if not is_instance_valid(key):
				_room_slide.erase(key)
		return
	var slide: Dictionary = _room_slide.get(room, {})
	var exiting := bool(slide.get("exiting", false))
	_room_slide.erase(room)
	room.is_sliding = false
	room.position = _room_home.get(room, room.position)
	if exiting:
		room.visible = false

# ------------------------------------------------------------------
# Bulk floor-transition slides (TransitionOverlay, Phase P3)
# ------------------------------------------------------------------

## Slides every currently visible room down and off screen — the
## "leave through the bottom" half of a floor transition. Returns the
## number of rooms animated (0 means there was nothing to move).
func slide_all_out() -> int:
	_bulk_exit_rooms.clear()
	var count := 0
	for room in _room_world.registry.get_rooms():
		if room == null or not room.visible:
			continue
		_bulk_exit_rooms[room] = true
		_start_room_slide(room, true)
		count += 1
	return count

## Slides every currently visible room in from above — the "arrive
## from the top" half, played after the destination floor exists.
## Hidden rooms stay hidden; they appear later via normal visibility.
## Rooms mid EXIT slide are the should-be-hidden set: their exit
## tween keeps room.visible true until it finishes, so without this
## check slide_all_in would kill the exit, slide them in, and leave
## them visible forever (nothing re-evaluates visibility afterwards).
func slide_all_in() -> int:
	_bulk_exit_rooms.clear()
	var count := 0
	for room in _room_world.registry.get_rooms():
		if room == null or not room.visible:
			continue
		var slide: Dictionary = _room_slide.get(room, {})
		if bool(slide.get("exiting", false)):
			_kill_room_slide(room)
			room.position = _room_home.get(room, room.position)
			room.visible = false
			continue
		_start_room_slide(room, false)
		count += 1
	return count

## Failure recovery: snaps every room that slide_all_out moved back
## to its home position and visibility. Used when a transition is
## rejected, times out, or the switch callable fails — the old floor
## was never destroyed, so it simply reappears.
func slide_all_home() -> void:
	for room in _bulk_exit_rooms.keys():
		if not is_instance_valid(room):
			continue
		_kill_room_slide(room)
		room.position = _room_home.get(room, room.position)
		room.is_sliding = false
		room.visible = true
	_bulk_exit_rooms.clear()

# ------------------------------------------------------------------
# Connection markers
# ------------------------------------------------------------------

## Rebuilds the optional ground-marker sprites for every registered
## room's connection cells. A marker is drawn only when the connection
## (or the RoomWorld's per-type texture) provides a texture, so worlds
## without marker art are unaffected.
func refresh_connection_markers() -> void:
	for room in _room_world.registry.get_rooms():
		_rebuild_room_markers(room)

func _rebuild_room_markers(room: Room) -> void:
	if room == null:
		return
	var holder: Node2D = _marker_nodes.get(room)
	if holder == null or not is_instance_valid(holder):
		holder = Node2D.new()
		holder.name = "ConnectionMarkers"
		room.add_child(holder)
		_marker_nodes[room] = holder
	for child in holder.get_children():
		child.queue_free()
	if room.grid == null:
		return
	for connection in _room_world.connections.get_all_connections():
		var traversal := connection.traversal_for(room.room_coordinates)
		if traversal.is_empty():
			continue
		var texture := _marker_texture_for(connection)
		if texture == null:
			continue
		var exits: Array[Vector2i] = traversal["exits"]
		if exits.is_empty():
			continue
		var center := Vector2.ZERO
		var best_depth := -INF
		for cell in exits:
			center += Vector2(cell)
			var depth := _marker_depth(room, cell)
			if depth > best_depth:
				best_depth = depth
		center /= float(exits.size())
		var sprite := Sprite2D.new()
		sprite.name = "Marker_%s" % str(connection.connection_id)
		sprite.texture = texture
		sprite.centered = true
		sprite.texture_filter = CanvasItem.TEXTURE_FILTER_PARENT_NODE
		sprite.position = room.grid.grid_to_screen_position(center, 0.0)
		# Ground decal: above floor tiles, below blocks standing on the cell.
		sprite.z_index = int(best_depth) - 1
		holder.add_child(sprite)
		room.apply_deemphasis_to(sprite)

func _marker_texture_for(connection: RoomConnection) -> Texture2D:
	if connection == null:
		return null
	if connection.marker_texture != null:
		return connection.marker_texture
	match connection.connection_type:
		RoomConnection.ConnectionType.DOOR:
			return _room_world.door_marker_texture
		RoomConnection.ConnectionType.CORRIDOR:
			return _room_world.corridor_marker_texture
		RoomConnection.ConnectionType.STAIRWAY:
			return _room_world.stairway_marker_texture
		RoomConnection.ConnectionType.PORTAL:
			return _room_world.portal_marker_texture
	return null

func _marker_depth(room: Room, cell: Vector2i) -> float:
	if room.block_layer != null:
		return float(room.block_layer.depth_for_cell(cell))
	var world_cell := room.grid.depth_cell(room.world_cell_coordinates(cell))
	return float((world_cell.x + world_cell.y) * 48 + world_cell.y * 6)

func _kill_room_slide(room: Room) -> void:
	var slide: Dictionary = _room_slide.get(room, {})
	var tween: Tween = slide.get("tween")
	if tween != null and is_instance_valid(tween):
		tween.kill()
	_room_slide.erase(room)
	if is_instance_valid(room):
		room.is_sliding = false

# ------------------------------------------------------------------
# Neighbor concealment (primary room's show_outside option)
# ------------------------------------------------------------------

## When the primary room has show_outside=false, every edge-adjacent
## room fades out completely (floors, tiles, blocks, markers); they
## fade back in otherwise. Runs on every emphasis transition so
## room/primary/connection changes re-evaluate it.
func _update_neighbor_concealment() -> void:
	var primary := _room_world.get_room(_room_world.primary_room_coordinates)
	var conceal := primary != null and not primary.show_outside
	var hidden_set := {}
	if conceal:
		var primary_sections := primary.global_sections()
		for other in _room_world.registry.get_rooms():
			if other == null or other == primary:
				continue
			for other_section in other.global_sections():
				var touches := false
				for primary_section in primary_sections:
					if _rects_adjacent(primary_section, other_section):
						touches = true
						break
				if touches:
					hidden_set[other] = true
					break
	for room in _room_world.registry.get_rooms():
		if room == null:
			continue
		_apply_concealment(room, hidden_set.has(room))

## Adjacency for concealment: bounds that touch along an edge OR at a
## corner (diagonal rooms are hidden too). Rooms never overlap, so
## inclusive bounds comparison is sufficient.
static func _rects_adjacent(a: Rect2i, b: Rect2i) -> bool:
	var a_end := a.position + a.size
	var b_end := b.position + b.size
	var x_touch := b.position.x <= a_end.x and b_end.x >= a.position.x
	var y_touch := b.position.y <= a_end.y and b_end.y >= a.position.y
	return x_touch and y_touch

## Fades the whole room (room.modulate reaches every descendant layer)
## to alpha 0, or back to its recorded alpha. room.visible stays under
## neighborhood control, so concealment never fights slide/show logic.
func _apply_concealment(room: Room, hidden: bool) -> void:
	if _concealed_rooms.has(room) == hidden:
		return
	_kill_conceal_tween(room)
	var duration := _room_world.emphasis_transition_duration
	if hidden:
		if not _concealed_rooms.has(room):
			_concealed_rooms[room] = room.modulate.a
		_tween_room_alpha(room, 0.0, duration)
	else:
		var alpha: float = _concealed_rooms.get(room, 1.0)
		_concealed_rooms.erase(room)
		_tween_room_alpha(room, alpha, duration)

func _tween_room_alpha(room: Room, target: float, duration: float) -> void:
	if duration <= 0.0 or not is_inside_tree():
		room.modulate.a = target
		return
	var tween := create_tween()
	tween.tween_property(room, "modulate:a", target, duration) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_conceal_tweens[room] = tween

func _kill_conceal_tween(room: Room) -> void:
	var tween: Tween = _conceal_tweens.get(room)
	if tween != null and is_instance_valid(tween):
		tween.kill()
	_conceal_tweens.erase(room)
