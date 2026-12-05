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
## Lamp furniture → light emitter: energy seeds the BFS level
## (round(energy*12): luxury 12 … candle 5). radius/color are legacy
## pool fields, no longer read by the level system.
const LAMP_DEFS := {
	&"luxury_lamp": {"color": Color(1.0, 0.72, 0.38), "radius": 150.0, "energy": 1.0},
	&"garden_lamp": {"color": Color(0.55, 0.85, 0.6), "radius": 130.0, "energy": 0.9},
	&"broken_lamp": {"color": Color(1.0, 0.55, 0.28), "radius": 85.0, "energy": 0.5},
	&"broken_candle_lamp": {"color": Color(1.0, 0.5, 0.22), "radius": 62.0, "energy": 0.38},
}
const MAX_LIGHT_LEVEL := 12
const LIGHT_DIRS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0),
	Vector2i(0, 1), Vector2i(0, -1)]

var _room_world: RoomWorld
var _floor_manager: FloorManager
var _room_materials: Dictionary = {}
## Sun/cloud state pushed by DayNightCycle.set_sky_grade: the sun's
## peak level (0-12, day ramp) and cloud coverage (0-1, weather
## scaled). clouds_enabled is the /clouds debug override.
var _sun_level := 0
var _cloud_cover := 0.0
var clouds_enabled := true
## World cells owned by OUTDOOR rooms — the only cells the sun and
## cloud shadows apply to. Rebuilt inside _compute_world_light_field.
var _sun_cells: Array[Vector2i] = []
## {world cell -> cloud cap level} for cells under a cloud; rebuilt
## on a slow tick while the sun is up so shadows drift.
var _cloud_caps: Dictionary = {}
var _cloud_acc := 0.0
## Rooms containing outdoor cells the player can currently see —
## cloud ticks only compute/re-apply these; interiors and hidden
## rooms can't see sun or clouds so touching their sprites is
## wasted work. Refreshed every cloud tick + field recompute.
var _sun_rooms: Dictionary = {}
## room -> Array[Vector2i] of its world cells, cached so the 1s
## cloud tick doesn't re-iterate every room's cell dict. Invalidated
## on cells_changed/forget_room.
var _sun_cell_cache: Dictionary = {}
## Bulk-update suspend counter: FloorManager wraps whole-floor
## rebuilds (materialize + save hydration) so the per-room signal
## storm doesn't trigger an O(rooms²) reconfigure pass and one world
## BFS per room. While suspended, light-level application, the field
## recompute, cloud ticks, and marker rebuilds all defer; resume
## marks the field dirty and flushes everything once, coalesced.
var _bulk_suspend := 0
var _bulk_refresh_queued := false
var _markers_suspended := false
## room -> lighting-exempt material for lamp sprites: same shader and
## synced deemphasis strength, but lighting uniforms stay at defaults
## (identity) so lamps look normal at night/in weather.
var _emissive_mats: Dictionary = {}
## room -> {light level int -> ShaderMaterial}: sprites near a lamp
## get the level material matching their cell's distance (12 = clear,
## fading toward the room ambient). Level 0 keeps the room material.
var _level_mats: Dictionary = {}
## World-space light field shared by ALL rooms of this RoomWorld:
## {world cell -> level}. Light propagates through open room edges —
## a lamp spills through a doorway into the next room — while walls
## still occlude. Recomputed lazily when _light_field_dirty.
var _world_light_field: Dictionary = {}
var _light_field_dirty := true
## room -> the exact bound Callable connected to its cells_changed
## signal for light-level re-application (tile/carpet resyncs must run
## first, hence deferred). Storing the callable lets forget_room
## disconnect it: queue_free'd rooms stay alive until end of frame, and
## without the stored handle a stale connection would make the next
## _apply_light_levels re-connect the same callable and log a
## duplicate-connection error.
var _level_listening: Dictionary = {}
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
	_emissive_mats.erase(room)
	_level_mats.erase(room)
	_sun_cell_cache.erase(room)
	_sun_rooms.erase(room)
	_disconnect_room_cells(room)
	_light_field_dirty = true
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
			# No material → light levels strip back to plain sprites.
			_apply_light_levels(room)
			_level_mats.erase(room)
		return
	var mat := _ensure_room_material(room)
	_configure_room_mat(mat, room)
	mat.set_shader_parameter(&"strength", strength)
	var emat: ShaderMaterial = _emissive_mats.get(room)
	if emat != null:
		emat.set_shader_parameter(&"strength", strength)
	var levels: Dictionary = _level_mats.get(room, {})
	for lmat in levels.values():
		if is_instance_valid(lmat):
			lmat.set_shader_parameter(&"strength", strength)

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
## for outdoor rooms (day/night cycle), mood tint for cozy/dark
## interiors. Lamp lighting is the level system, not shader pools.
## Re-runs only when the light_type signature changed.
func _configure_room_mat(mat: ShaderMaterial, room: Room) -> void:
	var light_type := _room_light_type(room)
	if _room_light_sig.get(room, -1) == light_type:
		return
	_room_light_sig[room] = light_type
	_push_light_config(mat, room)
	# Level materials must mirror the room's light config — they are
	# created lazily and re-configured here on every type change.
	var levels: Dictionary = _level_mats.get(room, {})
	for lmat in levels.values():
		if is_instance_valid(lmat):
			_push_light_config(lmat, room)
	_apply_lamp_emissive(room)
	_apply_light_levels(room)

## Writes sky_grade/mood uniforms for one material — shared
## by the room material and every per-level material so they always
## agree on the room's ambient. Lamp lighting is the level system;
## the shader's analytic pools were removed entirely.
func _push_light_config(mat: ShaderMaterial, room: Room) -> void:
	var light_type := _room_light_type(room)
	# sky_grade gates the sky-gradient read for EVERY material'd room:
	# outdoor rooms use it as their ambient directly; cozy/dark rooms
	# blend their mood tint toward it as the grade brightens (day
	# factor in the shader). Building rooms never reach this code.
	mat.set_shader_parameter(&"sky_grade", 1.0)
	var mood: Color = ROOM_MOOD.get(light_type, Color(1, 1, 1, 1))
	var has_mood := ROOM_MOOD.has(light_type)
	mat.set_shader_parameter(&"mood_active", 1.0 if has_mood else 0.0)
	mat.set_shader_parameter(&"mood_tint", mood)
	# The old analytic lamp pools are gone — block-light LEVELS
	# (the world-space BFS field) are the only lamp lighting now.

## Furniture edits move/add/remove lamps — refresh the pool uniforms
## on every material'd room (cheap; edits are rare).
func _on_room_content_changed() -> void:
	# Block/furniture edits can add, move, or remove lamps AND change
	# which cells are solid — both feed the shared light field, so it
	# must be recomputed before any room re-applies its levels.
	_light_field_dirty = true
	if _bulk_suspend > 0:
		return
	for room in _room_materials.keys():
		if is_instance_valid(room) and is_instance_valid(_room_materials[room]):
			_room_light_sig.erase(room)
			_configure_room_mat(_room_materials[room], room)

## DayNightCycle pushes the CURRENT sky grade (post weather dim/desat)
## plus the camera transform every frame — outdoor rooms multiply
## their sprites by it per pixel; mood rooms ignore it.
func set_sky_grade(top: Color, bottom: Color, screen_height_px: float,
		cam_center: Vector2, cam_zoom: float, sun_level := 0, cloud_cover := 0.0) -> void:
	# The sun level feeds the light field's outdoor overlay — an int
	# step only happens ~12×/day, so refreshing sprites on change is
	# cheap and keeps dawn/dusk ramps smooth.
	if sun_level != _sun_level:
		_sun_level = sun_level
		_light_field_dirty = true
		_reapply_all_light_levels()
	_cloud_cover = cloud_cover if clouds_enabled else 0.0
	# Vibrance: a small daylight floor keeps clear-day sprites from
	# reading flat, rising toward 1.3 as the grade darkens so night
	# colors stay rich. Building rooms carry no material — the ~5%
	# day boost only affects outdoors, which is the intent.
	var avg_luma := (top.get_luminance() + bottom.get_luminance()) * 0.5
	var vibrance := clampf(1.05 + (1.0 - avg_luma) * 0.35, 1.0, 1.3)
	var mats: Array = _room_materials.values()
	for levels in _level_mats.values():
		mats.append_array(levels.values())
	for mat in mats:
		if is_instance_valid(mat):
			mat.set_shader_parameter(&"grade_top", top)
			mat.set_shader_parameter(&"grade_bottom", bottom)
			mat.set_shader_parameter(&"grade_vibrance", vibrance)
			mat.set_shader_parameter(&"screen_height_px", screen_height_px)
			mat.set_shader_parameter(&"cam_center", cam_center)
			mat.set_shader_parameter(&"cam_zoom", cam_zoom)
			mat.set_shader_parameter(&"sun_level", float(_sun_level))

## Per-room material for lamp sprites: identical deemphasis shader,
## but sky_grade/mood/lamp uniforms stay at defaults so the sprite is
## never darkened by night, weather, or room mood. strength is synced
## in _set_room_strength so lamps still dim with a deemphasized room.
func _emissive_material(room: Room) -> ShaderMaterial:
	var mat: ShaderMaterial = _emissive_mats.get(room)
	if mat == null or not is_instance_valid(mat):
		mat = ShaderMaterial.new()
		mat.shader = NEIGHBOR_DEEMPHASIS_SHADER
		_set_deemphasis_params(mat)
		# Same strength seeding as level materials — see _level_material.
		mat.set_shader_parameter(&"strength", _current_emphasis(room))
		# Lighting stays OFF: no sky grade, no mood — the sprite
		# renders at full brightness always.
		mat.set_shader_parameter(&"sky_grade", 0.0)
		mat.set_shader_parameter(&"mood_active", 0.0)
		_emissive_mats[room] = mat
	return mat

## Points every lamp block's sprites at the room's emissive material.
## Runs on light-configure (covers placements via room_content_changed)
## and after set_deemphasis re-applies the room material.
func _apply_lamp_emissive(room: Room) -> void:
	if room.block_layer == null:
		return
	var emat := _emissive_material(room)
	for block in room.block_layer.blocks:
		if LAMP_DEFS.has(block.block_id):
			var items: Array[CanvasItem] = []
			room._gather_canvas_items(block, items)
			for item in items:
				item.material = emat

# ------------------------------------------------------------------
# Block light levels (Minecraft-style, per sprite)
# ------------------------------------------------------------------

## Lazily creates the ShaderMaterial for one light level in a room.
## Same shader + deemphasis params + the room's light config, plus
## light_level — the shader lerps ambient toward warm white by
## level/12, so 11 is "almost clear" and 12 is fully lit.
func _level_material(room: Room, level: int) -> ShaderMaterial:
	var levels: Dictionary = _level_mats.get(room, {})
	var mat: ShaderMaterial = levels.get(level)
	if mat == null or not is_instance_valid(mat):
		mat = ShaderMaterial.new()
		mat.shader = NEIGHBOR_DEEMPHASIS_SHADER
		_set_deemphasis_params(mat)
		# Seed strength with the room's CURRENT emphasis — otherwise a
		# material created mid-session (first lamp placement) sits at
		# the shader default strength=1.0 (full deemphasis) until the
		# next transition syncs it.
		mat.set_shader_parameter(&"strength", _current_emphasis(room))
		mat.set_shader_parameter(&"light_level", float(level))
		_push_light_config(mat, room)
		levels[level] = mat
		_level_mats[room] = levels
	return mat

## Recomputes the shared world light field when dirty: every lamp
## cell (world coords) seeds at its energy-derived max level
## (luxury 12 … candle 5), then BFS expands orthogonally across ALL
## registered rooms — each step costs 1, entering a solid-occupied
## cell costs +1 (soft occlusion), and each height unit of floor
## elevation difference costs +1 (vertical degradation). Light flows
## through open room edges/doorways but never through walls or
## unregistered space.
func _compute_world_light_field() -> Dictionary:
	_world_light_field = {}
	_light_field_dirty = false
	if _room_world == null or not is_instance_valid(_room_world):
		return {}
	# world_cell -> {"room": Room, "local": Vector2i}
	var info := {}
	var seeds: Array = []
	for room in _room_world.registry.get_rooms():
		if room == null or room.grid == null:
			continue
		for coord in room.cells.keys():
			var local := coord as Vector2i
			info[room.cell_origin + local] = {"room": room, "local": local}
		if room.block_layer == null:
			continue
		for block in room.block_layer.blocks:
			var def: Dictionary = LAMP_DEFS.get(block.block_id, {})
			if def.is_empty():
				continue
			var lamp_level := clampi(int(round(float(def["energy"]) * MAX_LIGHT_LEVEL)),
				1, MAX_LIGHT_LEVEL)
			for cell in block.occupied_cells():
				seeds.append([room.cell_origin + cell, lamp_level])
	var levels := {}
	# Bucket queue: levels are ints in [1, MAX_LIGHT_LEVEL] and every
	# propagation step costs >= 1, so cells can be processed in
	# strictly decreasing level order — bucket[ lvl ] holds the cells
	# waiting at that level. This replaces the old O(frontier) max
	# scan per pop, which was O(n²) on floor-sized worlds.
	var buckets: Array = []
	buckets.resize(MAX_LIGHT_LEVEL + 1)
	for i in buckets.size():
		buckets[i] = []
	for emit in seeds:
		var cell: Vector2i = emit[0]
		var seed_level: int = emit[1]
		if seed_level > int(levels.get(cell, 0)):
			levels[cell] = seed_level
			buckets[seed_level].append(cell)
	var lvl := MAX_LIGHT_LEVEL
	while lvl > 0:
		var bucket: Array = buckets[lvl]
		if bucket.is_empty():
			lvl -= 1
			continue
		var cur: Vector2i = bucket.pop_back()
		# Stale entry: the cell was improved to a higher level after
		# this one was queued (its newer entry sits in a higher bucket
		# and was already processed).
		if int(levels.get(cur, 0)) != lvl:
			continue
		for dir in LIGHT_DIRS:
			var next := cur + dir
			if not info.has(next):
				continue
			var nl := lvl - _world_step_cost(info, cur, next)
			if nl <= 0 or nl <= int(levels.get(next, 0)):
				continue
			levels[next] = nl
			buckets[nl].append(next)
	# Sun + cloud overlay (day only): every VISIBLE outdoor cell gets
	# the sun's level capped by its cloud shadow; lamp light still
	# wins via max — a lamp under a cloud keeps its pool. Interiors
	# and rooms the player can't see never get sun levels.
	_refresh_sun_set()
	if _sun_level > 0:
		for wc in _sun_cells:
			var cap := int(_cloud_caps.get(wc, MAX_LIGHT_LEVEL))
			var eff := mini(_sun_level, cap)
			if eff > int(levels.get(wc, 0)):
				levels[wc] = eff
	_world_light_field = levels
	return levels

# ------------------------------------------------------------------
# Cloud shadows
# ------------------------------------------------------------------

## Slow tick: rebuild the drifting cloud caps while the sun is up,
## then refresh every material'd room when the pattern actually
## changed (integer levels mean most ticks are no-ops).
## Debug/chat (/clouds): force the next _process tick to rebuild
## cloud caps immediately instead of waiting out the accumulator.
func refresh_clouds() -> void:
	_cloud_acc = 999.0

func _process(delta: float) -> void:
	_cloud_acc += delta
	if _cloud_acc < 1.0:
		return
	_cloud_acc = 0.0
	_update_cloud_field()

func _update_cloud_field() -> void:
	if _bulk_suspend > 0:
		return
	var want := _sun_level > 0 and _cloud_cover > 0.02 and clouds_enabled
	if not want:
		if not _cloud_caps.is_empty() or not _sun_rooms.is_empty():
			_cloud_caps.clear()
			_sun_rooms.clear()
			_sun_cells.clear()
			_light_field_dirty = true
			_reapply_all_light_levels()
		return
	# The visible outdoor set changes as the player moves — refresh it
	# every tick so off-screen rooms cost zero noise/reapply work.
	var set_changed := _refresh_sun_set()
	var caps := {}
	var t := Time.get_ticks_msec() / 1000.0
	for wc in _sun_cells:
		var cap := _cloud_cap_at(wc, t)
		if cap < MAX_LIGHT_LEVEL:
			caps[wc] = cap
	if caps != _cloud_caps or set_changed:
		_cloud_caps = caps
		_light_field_dirty = true
		_reapply_all_light_levels()

## Rebuilds _sun_rooms/_sun_cells from currently-revealed outdoor
## rooms. Returns true when membership changed so callers can force
## a sprite refresh even if the cap pattern itself didn't move.
func _refresh_sun_set() -> bool:
	var rooms := {}
	var cells: Array[Vector2i] = []
	if _room_world != null and is_instance_valid(_room_world):
		for room in _room_world.registry.get_rooms():
			if room == null:
				continue
			if _room_light_type(room) != FloorRoomSpec.LightType.OUTDOOR:
				continue
			if not is_room_revealed(room):
				continue
			rooms[room] = true
			cells.append_array(_room_world_cells(room))
	var changed := rooms != _sun_rooms
	_sun_rooms = rooms
	_sun_cells = cells
	return changed

## Cached world-cell list for one room — room.cells is a dict that
## doesn't change often, so iterating it once per room beats doing
## it every cloud tick.
func _room_world_cells(room: Room) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	var cached: Variant = _sun_cell_cache.get(room)
	if cached is Array and not (cached as Array).is_empty():
		return cached
	for coord in room.cells.keys():
		cells.append(room.cell_origin + coord as Vector2i)
	_sun_cell_cache[room] = cells
	return cells

## Re-push light levels — cloud drift only affects VISIBLE outdoor
## rooms, so interiors and off-screen rooms keep their sprites
## untouched between ticks.
func _reapply_all_light_levels() -> void:
	for room in _sun_rooms.keys():
		if is_instance_valid(room):
			_apply_light_levels(room)

# ------------------------------------------------------------------
# Bulk-update suspend (floor rebuilds)
# ------------------------------------------------------------------

## Marks the start of a bulk world rebuild (floor materialize +
## save hydration). Re-entrant: nested suspends count down.
func suspend_light_updates() -> void:
	_bulk_suspend += 1

## Marks the end of a bulk rebuild. The last resume queues ONE
## deferred flush: recompute the world light field once, then
## re-configure + re-apply levels for every material'd room — the
## same work _on_room_content_changed would have done per signal,
## coalesced across the whole rebuild.
func resume_light_updates() -> void:
	if _bulk_suspend <= 0:
		return
	_bulk_suspend -= 1
	if _bulk_suspend > 0:
		return
	_light_field_dirty = true
	_queue_bulk_refresh()
	if _markers_suspended:
		_markers_suspended = false
		refresh_connection_markers()

func _queue_bulk_refresh() -> void:
	if _bulk_refresh_queued:
		return
	_bulk_refresh_queued = true
	call_deferred(&"_flush_bulk_refresh")

func _flush_bulk_refresh() -> void:
	_bulk_refresh_queued = false
	if _bulk_suspend > 0:
		return
	if _light_field_dirty:
		_compute_world_light_field()
	for room in _room_materials.keys():
		if is_instance_valid(room) and is_instance_valid(_room_materials[room]):
			_room_light_sig.erase(room)
			_configure_room_mat(_room_materials[room], room)

## Cloud shadow level for one world cell: 12 = open sky, lower =
## shaded. Two noise layers — big sparse blobs drop cells toward 5
## (deep shade with a natural ring from the smooth mask), many tiny
## dots drop toward 8 (lighter shade). Coverage scales the
## noise threshold so morning brings sparse light shadows that
## deepen to full pattern by midday.
func _cloud_cap_at(wc: Vector2i, t: float) -> int:
	var cover := _cloud_cover
	var lo := 1.0 - cover
	# Medium clouds: ~7-cell blobs, barely drifting.
	var p1 := Vector2(wc) * 0.15 + Vector2(t * 0.18, t * 0.07)
	var m1 := smoothstep(0.52 + lo * 0.25, 0.68 + lo * 0.25, _vnoise(p1))
	var cap := MAX_LIGHT_LEVEL
	if m1 > 0.001:
		cap = int(round(lerpf(float(MAX_LIGHT_LEVEL), 5.0, m1)))
	# Small clouds: ~2-cell dots, denser, also slow — lighter shade.
	var p2 := Vector2(wc) * 0.55 + Vector2(t * 0.33 + 40.0, t * 0.13)
	var m2 := smoothstep(0.5 + lo * 0.25, 0.64 + lo * 0.25, _vnoise(p2))
	if m2 > 0.001:
		cap = mini(cap, int(round(lerpf(float(MAX_LIGHT_LEVEL), 8.0, m2))))
	return cap

## 2D value noise, deterministic per position — clouds are a pure
## function of world cell + time, so every client sees the same sky.
func _vnoise(p: Vector2) -> float:
	var i := Vector2i(floori(p.x), floori(p.y))
	var f := p - Vector2(i)
	var u := f * f * (Vector2(3.0, 3.0) - f * 2.0)
	var a := _hash2(i.x, i.y)
	var b := _hash2(i.x + 1, i.y)
	var c := _hash2(i.x, i.y + 1)
	var d := _hash2(i.x + 1, i.y + 1)
	return lerpf(lerpf(a, b, u.x), lerpf(c, d, u.x), u.y)

## Integer lattice hash — called ~8× per cell per tick, so it must
## stay cheap; sin-based hashes showed up in profiling.
func _hash2(x: int, y: int) -> float:
	var h := (x * 374761393 + y * 668265263) & 0x7fffffff
	h = (h ^ (h >> 13)) * 1274126177
	return float((h ^ (h >> 16)) & 0x7fffffff) / 2147483647.0

func _ensure_world_light_field() -> void:
	if _light_field_dirty and _bulk_suspend == 0:
		_compute_world_light_field()

## Propagation cost between two world cells: 1 normally, +1 when the
## target holds a solid block, +1 per height unit of floor elevation
## difference. Cell info resolves which room owns each world cell.
func _world_step_cost(info: Dictionary, from_cell: Vector2i, to_cell: Vector2i) -> int:
	var to_info: Dictionary = info[to_cell]
	var room: Room = to_info["room"]
	var local: Vector2i = to_info["local"]
	var cost := 1
	if room.block_layer != null:
		for block in room.block_layer.get_blocks_at(local):
			if block.solid:
				cost += 1
				break
	var from_info: Dictionary = info[from_cell]
	var h_to := _cell_light_height(room, local)
	var h_from := _cell_light_height(from_info["room"], from_info["local"])
	var dz := absf(h_to - h_from)
	if dz > 0.01:
		cost += int(ceil(dz))
	return cost

## The floor height light propagates at: the cell's tile elevation
## plus the highest block BASE elevation (where blocks sit, not their
## tops — a lamp's own height must not shadow its neighbors). Light
## degrades climbing genuinely elevated floors; per-sprite materials
## can't shade a wall's top anyway.
func _cell_light_height(room: Room, cell: Vector2i) -> float:
	var h := 0.0
	var rc: RoomCell = room.cells.get(cell)
	if rc != null:
		h = rc.tile_elevation
	if room.block_layer != null:
		for block in room.block_layer.get_blocks_at(cell):
			if block.solid:
				h = maxf(h, block.elevation)
	return h

## Connects a room's cells_changed to light-level re-application exactly
## once. The is_connected guard makes this idempotent even if forget_room
## was skipped (e.g. a room freed outside unregister_room), and the bound
## Callable is stored so _disconnect_room_cells can remove it later.
func _listen_room_cells(room: Room) -> void:
	if _level_listening.has(room):
		return
	var listener := _on_room_cells_changed.bind(room)
	if not room.cells_changed.is_connected(listener):
		room.cells_changed.connect(listener)
	_level_listening[room] = listener

## Drops the cells_changed connection recorded for a room. forget_room
## calls this before registry removal / queue_free so the signal can
## never outlive its visual state.
func _disconnect_room_cells(room: Room) -> void:
	var listener: Variant = _level_listening.get(room)
	_level_listening.erase(room)
	if listener is Callable and is_instance_valid(room) \
			and room.cells_changed.is_connected(listener):
		room.cells_changed.disconnect(listener)

## Recomputes every lit sprite's material: floor tiles and carpets
## per cell, blocks/furniture per brightest occupied cell. Sprites at
## level 0 (or in rooms with no material, e.g. buildings) get the
## room's own deemphasis material — or null — so removing a lamp
## restores the plain look.
func _apply_light_levels(room: Room) -> void:
	if room == null or not is_instance_valid(room) or _bulk_suspend > 0:
		return
	_listen_room_cells(room)
	var room_mat := room.deemphasis_material
	# The light field is world-space and shared: this room may be lit
	# by a lamp in a NEIGHBORING room shining through a doorway.
	# _on_room_content_changed marks it dirty — cells_changed (tile
	# repaints) doesn't move emitters or solids, so it stays clean.
	_ensure_world_light_field()
	var field := _world_light_field
	var origin := room.cell_origin
	# No lamps anywhere and no level materials ever created → every
	# sprite already carries the room material via deemphasis.
	if field.is_empty() and not _level_mats.has(room):
		return
	var tile_layer := room.get_node_or_null(^"TileLayer") as TileLayer
	var carpet_layer := room.get_node_or_null(^"CarpetLayer") as CarpetLayer
	for coord in room.cells.keys():
		var cell_coord := coord as Vector2i
		var world_cell := origin + cell_coord
		var lvl := int(field.get(world_cell, 0))
		var mat: Material = room_mat
		if lvl > 0 and room_mat != null:
			mat = _level_material(room, lvl)
		if tile_layer != null:
			tile_layer.apply_cell_material(cell_coord, mat)
		var cell: RoomCell = room.cells[coord]
		if carpet_layer != null and cell != null and cell.carpet != null \
				and cell.carpet_anchor == cell_coord:
			# Multi-cell carpets take the brightest level under them.
			var footprint := cell.carpet.rotated_footprint(cell.carpet_rotation_degrees)
			var carpet_lvl := 0
			for fx in range(footprint.x):
				for fy in range(footprint.y):
					carpet_lvl = maxi(carpet_lvl,
						int(field.get(world_cell + Vector2i(fx, fy), 0)))
			var carpet_mat: Material = room_mat
			if carpet_lvl > 0 and room_mat != null:
				carpet_mat = _level_material(room, carpet_lvl)
			carpet_layer.apply_cell_material(cell_coord, carpet_mat)
	if room.block_layer != null:
		for block in room.block_layer.blocks:
			if LAMP_DEFS.has(block.block_id):
				continue
			var lvl := 0
			for occupied in block.occupied_cells():
				lvl = maxi(lvl, int(field.get(origin + occupied, 0)))
			var block_mat: Material = room_mat
			if lvl > 0 and room_mat != null:
				block_mat = _level_material(room, lvl)
			var items: Array[CanvasItem] = []
			room._gather_canvas_items(block, items)
			for item in items:
				if item.material != block_mat:
					item.material = block_mat
	if field.is_empty():
		_level_mats.erase(room)

## Material for a dynamic sprite (player, enemy) standing on a
## room-local cell: the level material matching that cell's light
## level, or the room's own deemphasis material when unlit. Level
## materials are created on demand with the room's current config.
func material_for_cell(room: Room, cell: Vector2i) -> Material:
	if room == null:
		return null
	var room_mat := room.deemphasis_material
	_ensure_world_light_field()
	var field := _world_light_field
	if field.is_empty() or room_mat == null:
		return room_mat
	var lvl := int(field.get(room.cell_origin + cell, 0))
	if lvl <= 0:
		return room_mat
	return _level_material(room, lvl)

## Tile/carpet resyncs recreate sprites with the room material —
## deferred so the layer's own deferred resync runs first, then we
## re-apply the light levels on top.
func _on_room_cells_changed(room: Room) -> void:
	_sun_cell_cache.erase(room)
	if is_instance_valid(room):
		call_deferred(&"_apply_light_levels", room)

func _ensure_room_material(room: Room) -> ShaderMaterial:
	var mat: ShaderMaterial = _room_materials.get(room)
	if mat == null or not is_instance_valid(mat):
		mat = ShaderMaterial.new()
		mat.shader = NEIGHBOR_DEEMPHASIS_SHADER
		_set_deemphasis_params(mat)
		_room_materials[room] = mat
		room.set_deemphasis(mat)
		_apply_lamp_emissive(room)
		_apply_light_levels(room)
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
	if _bulk_suspend > 0:
		_markers_suspended = true
		return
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
