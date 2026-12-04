class_name Player
extends CharacterBody2D

@export var grid: IsometricGrid
@export var block_layer: BlockLayer
@export var room: Room
## The RoomWorld this player belongs to. Multiplayer servers host one
## RoomWorld per occupied floor, so the "room_worlds" group lookup is
## ambiguous — every bind site (spawn, floor transition, snapshot
## apply, avatar spawn) must set this explicitly. Null falls back to
## the group lookup for tests and legacy single-world setups.
var room_world: RoomWorld
@export var room_size := Vector2i(10, 10)
@export var grid_position := Vector2i.ZERO
@export var elevation := 0.0
@export var height_units := 2.0
@export var max_step_height := 1.0
@export var sprite_texture: Texture2D
## Root of the active character set. Idle sprites come from the
## sprite_* exports (typically <root>/rotations/<dir>.png); walk cycles
## load from <root>/animations/Walking/<dir>/frame_*.png where <dir>
## is one of south-west/south-east/north-west/north-east. Swap this to
## try another character (e.g. Assets/Characters/cat/siamese).
@export var character_root := "res://Assets/Characters/cat/orange"
@export var sprite_down_right: Texture2D
@export var sprite_up_left: Texture2D
@export var sprite_down_left: Texture2D
@export var sprite_up_right: Texture2D
@export var facing_direction := Vector2i(1, 0)
@export var move_duration := 0.24
@export var hold_repeat_delay := 0.22
@export var buffer_movement_input := true
@export var sprite_bottom_offset := 0.0
## How many frames each walk cycle uses. 0 = all available frames;
## otherwise frames are sampled evenly across the cycle (e.g. 4 of 8
## keeps the full stride at half the framerate). Experiment knob.
@export var walk_frame_count := 8

var _is_moving := false
## True while the in-flight move tween crosses a room boundary
## (spatial or interactive connection). The overview camera suspends
## room-centering while this is set so the avatar stays in view
## through the room slide.
var room_transition_active := false
var _move_elapsed := 0.0
var _move_direction := Vector2i.ZERO
## True while the in-flight step is a held-key chain link: those glide
## at constant velocity (linear) instead of smoothstep, so holding a
## direction reads as continuous motion instead of pulse-per-cell.
var _move_linear := false
## Set by _start_move for the next _play_move call; consumed there.
var _chain_pending := false
## Extra y offset (px, positive = down) applied to the visual while a
## walk animation plays. Walk frames reserve the bottom of the canvas
## for the implied cell tile, so their feet sit higher in-frame than
## the idle sprites — measured once at startup, see
## _walk_ground_offsets.
var _walk_ground_offsets: Dictionary = {}
## Per-clip y offsets for the authored action/idle animations
## (attack_*, attacked_*, death), measured against the facing idle
## like _walk_ground_offsets. Empty for packs without the folders.
var _action_ground_offsets: Dictionary = {}
## Per-facing x offset centering the sprite's foot line on the node —
## measured from the idle art's lowest opaque row (direction → px,
## positive = art sits right of canvas center so sprite shifts left).
var _feet_center_offsets: Dictionary = {}
var _visual_base_y := 0.0
var _move_from := Vector2.ZERO
var _move_to := Vector2.ZERO
var _move_elev_from := 0.0
var _move_elev_to := 0.0
var _buffered_direction := Vector2i.ZERO
var _held_moves: Dictionary = {}
## Keyboard-walk cursor auto-hide: while WASD/arrows are held in
## normal mode and the mouse hasn't moved for MOUSE_IDLE_HIDE_MS, the
## OS cursor hides (Input.mouse_mode) and Room drops its hover tile.
## It stays hidden until the mouse moves again or the mode stops
## being normal (panel/combat/build mode restores it).
var mouse_hidden := false
var _last_mouse_pos := Vector2.ZERO
var _last_mouse_motion_msec := 0
var _mouse_pos_valid := false
const MOUSE_IDLE_HIDE_MS := 1000
## Combat path movement (CombatManager-driven): queued room-local
## steps {cell, elev} played through the normal _play_move pipeline
## at combat_move_duration — roughly half the exploration step time.
## combat_move_active stays true until the last step lands so combat
## input can lock meanwhile; exploration input is already locked by
## CombatManager.any_active during encounters.
var combat_move_duration := 0.12
var combat_move_active := false
var _combat_steps: Array = []
var _active_move_duration := 0.0

## True for network-driven avatars: remote-player replicas on clients
## and the server's authoritative bodies. They never join the "player"
## group (camera follow, placement ghost and blueprint hiding must keep
## finding only the local avatar) and ignore local movement input.
## Set BEFORE add_child — _ready reads it.
var network_remote := false
## When true, local movement input is ignored entirely (no prediction,
## no move_requested). MultiplayerManager sets this on clients until
## the authoritative world snapshot has been applied, so a client can
## never walk a world that does not match the server's.
var local_input_locked := false
## Floor portal trigger state: set when the player steps onto a portal
## cell and the deferred floor switch is pending. Blocks retriggering
## until the switch resolves (FloorManager.switch_floor is synchronous,
## so the flag only guards the short animation delay).
var _floor_portal_pending := false
## Delay between stepping onto a portal cell and the floor switch, so
## the step animation reads as walking through the doorway. Tests may
## shrink it to 0.
var floor_portal_delay := 0.18

## Emitted whenever the authoritative grid state (room/cell/elevation)
## settles after an accepted move. The dedicated server uses it to
## broadcast position updates; local single-player play ignores it.
signal authoritative_state_changed
## Emitted once per EXECUTED move step (including buffered steps and
## room transitions) — never for rejected or merely-buffered intents.
## MultiplayerManager forwards these to the server as validation
## requests, so the request stream matches the predicted step stream.
signal move_requested(direction: Vector2i)

@onready var visual: AnimatedSprite2D = $Visual
@onready var collision_shape: CollisionShape2D = $CollisionShape2D

func _ready() -> void:
	if block_layer == null and get_parent() is BlockLayer:
		block_layer = get_parent() as BlockLayer
	if grid == null:
		push_error("Player requires an IsometricGrid resource.")
	if not network_remote:
		add_to_group(&"player")
	else:
		add_to_group(&"net_avatar")
	_ensure_sprite_frames()
	_configure_collision()
	if visual != null:
		visual.animation_finished.connect(_on_animation_finished)
	_update_visual_metrics()
	_update_visual_position()
	snap_to_surface()

func setup(grid_resource: IsometricGrid, block_layer_resource: BlockLayer, new_grid_position: Vector2i, new_elevation: float) -> void:
	grid = grid_resource
	block_layer = block_layer_resource
	grid_position = new_grid_position
	elevation = new_elevation
	_cancel_movement()
	if is_node_ready():
		_ensure_sprite_frames()
		_configure_collision()
		_update_visual_metrics()
		_update_visual_position()

func place_at(new_grid_position: Vector2i, new_elevation: float) -> void:
	grid_position = new_grid_position
	elevation = new_elevation
	_cancel_movement()
	_update_visual_position()
	authoritative_state_changed.emit()
	# A teleport must not leave the camera a frame behind: notify it
	# now so large jumps snap immediately instead of flashing the
	# player at the old camera position for one rendered frame.
	# Remote avatars never drive the camera.
	if not network_remote and is_inside_tree():
		var world := get_tree().get_first_node_in_group(&"world") as WorldBootstrap
		if world != null and world.world_camera != null:
			world.world_camera.notify_target_teleported()

## Remote-avatar update: retarget room/cell/elevation to a state the
## server already validated and replay the same eased step locally.
## No validation happens here — trust the authority, not the packet.
func network_apply_state(target_room: Room, target_cell: Vector2i,
		target_elevation: float, face: Vector2i) -> void:
	if target_room == null:
		return
	room = target_room
	block_layer = target_room.block_layer
	room_size = target_room.size
	if _is_cardinal_direction(face):
		_set_facing(face)
	var from_screen := position
	var from_elevation := elevation
	grid_position = target_cell
	elevation = target_elevation
	var to_screen := _screen_position_for_cell(target_cell, target_elevation)
	_chain_pending = false
	_play_move(from_screen, to_screen, from_elevation, target_elevation)

func snap_to_surface() -> void:
	if block_layer != null:
		elevation = stand_elevation_at(grid_position)
	_cancel_movement()
	_update_visual_position()

func occupied_cells() -> Array[Vector2i]:
	return [grid_position]

func next_move_target() -> Vector2i:
	if _buffered_direction != Vector2i.ZERO:
		return grid_position + _buffered_direction
	return grid_position

func stand_elevation_at(cell: Vector2i) -> float:
	if block_layer == null:
		return 0.0
	return block_layer.get_surface_elevation(cell)

func movement_elevation_for(cell: Vector2i) -> float:
	return stand_elevation_at(cell)

func can_stand_at(cell: Vector2i) -> bool:
	if not _inside_room_bounds(cell):
		return false
	if block_layer == null:
		return true
	var surface := stand_elevation_at(cell)
	return block_layer.can_actor_stand(cell, surface, height_units) and block_layer.is_standable_surface(cell, surface)

func can_move_to(cell: Vector2i) -> bool:
	if not _inside_room_bounds(cell):
		return false
	var target_elevation := movement_elevation_for(cell)
	if absf(target_elevation - elevation) > max_step_height + 0.001:
		return false
	if block_layer == null:
		return true
	return block_layer.can_actor_stand(cell, target_elevation, height_units) and block_layer.is_standable_surface(cell, target_elevation)

func move_to(cell: Vector2i) -> bool:
	if not can_move_to(cell):
		return false
	_cancel_movement()
	var direction := cell - grid_position
	if _is_cardinal_direction(direction):
		_set_facing(direction)
	grid_position = cell
	elevation = movement_elevation_for(cell)
	_update_visual_position()
	authoritative_state_changed.emit()
	return true

func _cancel_movement() -> void:
	_is_moving = false
	room_transition_active = false
	_move_elapsed = 0.0
	_move_direction = Vector2i.ZERO
	_buffered_direction = Vector2i.ZERO
	_combat_steps.clear()
	combat_move_active = false
	_active_move_duration = 0.0

## True while a modal world UI (FloorPanel), Creation Mode, or an
## external input lock (multiplayer pre-sync) is active; movement
## input is ignored so the player can't walk behind the UI, interfere
## with floor editing, or act on an unsynchronized world.
## InventoryPanel is deliberately NOT here — it's a non-modal corner
## widget, so the player can walk around with the book open.
func _world_ui_blocked() -> bool:
	return local_input_locked \
		or FloorPanel.any_open(get_tree()) or FloorEditor.any_active(get_tree()) \
		or AvatarPanel.any_open(get_tree()) or DisciplinePanel.any_open(get_tree()) \
		or DebugChat.any_open(get_tree()) or ChestLootPanel.any_open(get_tree()) \
		or CombatManager.any_active(get_tree())

func request_move(direction: Vector2i) -> void:
	if direction == Vector2i.ZERO or _world_ui_blocked():
		return
	if _is_moving:
		if buffer_movement_input:
			_buffered_direction = direction
		return
	_buffered_direction = Vector2i.ZERO
	_start_move(direction)

## Cell-exact membership: shaped rooms only contain their footprint
## cells, so bounding-box holes count as outside the room (the player
## must transition into whatever actually occupies that world cell).
func _inside_room_bounds(cell: Vector2i) -> bool:
	if room != null:
		return room.has_footprint_cell(cell)
	return cell.x >= 0 and cell.y >= 0 and cell.x < room_size.x and cell.y < room_size.y

func _room_world() -> RoomWorld:
	if room_world != null and is_instance_valid(room_world):
		return room_world
	return get_tree().get_first_node_in_group(&"room_worlds") as RoomWorld

func _room_world_cell(local_cell: Vector2i) -> Vector2i:
	if room != null:
		return room.world_cell_coordinates(local_cell)
	return local_cell

func evaluate_transition(direction: Vector2i) -> Dictionary:
	var result := {
		"attempted": false,
		"valid": false,
		"reason": &"not a cardinal step",
		"room_coordinates": Vector2i.ZERO,
		"local_cell": Vector2i.ZERO,
		"surface_elevation": 0.0,
	}
	if direction == Vector2i.ZERO or room == null or room.grid == null:
		result["reason"] = &"no room context"
		return result
	if not _is_cardinal_direction(direction):
		return result
	# Room connections only matter when the step leaves the room; probing
	# an in-bounds step must not consult the exit graph (covered corner
	# cells would otherwise look like ambiguous exits).
	if _inside_room_bounds(grid_position + direction):
		result["reason"] = &"inside room"
		return result
	result["attempted"] = true
	var world := _room_world()
	if world == null:
		result["reason"] = &"no room world"
		return result
	# An explicit room connection covering this exit cell takes precedence
	# over geometric adjacency; its paired entry defines the destination.
	var dest_room: Room = null
	var dest_local := Vector2i.ZERO
	var exit := world.find_room_exit(room, grid_position, direction)
	if not exit.is_empty():
		dest_room = world.get_room(exit["room_id"]) as Room
		dest_local = exit["cell"]
		if dest_room == null:
			result["reason"] = &"connection destination missing"
			return result
	else:
		if world.require_explicit_connections:
			result["reason"] = &"no connection"
			return result
		var world_cell := _room_world_cell(grid_position) + direction
		dest_room = world.get_room_at_world_cell(world_cell) as Room
		if dest_room == null or dest_room == room:
			result["reason"] = &"no room beyond boundary"
			return result
		dest_local = world_cell - dest_room.cell_origin
		if not dest_room.has_footprint_cell(dest_local):
			result["reason"] = &"outside destination room"
			return result
	world.ensure_room_loaded(dest_room)
	var surface := 0.0
	var dest_layer := dest_room.block_layer
	if dest_layer != null:
		surface = dest_layer.get_surface_elevation(dest_local)
	result["surface_elevation"] = surface
	result["room_coordinates"] = dest_room.room_coordinates
	result["local_cell"] = dest_local
	if absf(surface - elevation) > max_step_height + 0.001:
		result["reason"] = &"step too high"
		return result
	if dest_layer != null and not (dest_layer.can_actor_stand(dest_local, surface, height_units) and dest_layer.is_standable_surface(dest_local, surface)):
		result["reason"] = &"destination blocked"
		return result
	result["valid"] = true
	return result

func _start_room_transition(direction: Vector2i) -> bool:
	var info := evaluate_transition(direction)
	if not bool(info.get("valid", false)):
		return false
	var world := _room_world()
	var dest_room := world.get_room(info["room_coordinates"]) as Room
	if dest_room == null:
		return false
	_set_facing(direction)
	move_requested.emit(direction)
	var previous_room := room
	var from_screen := position
	var previous_elevation := elevation
	room = dest_room
	block_layer = dest_room.block_layer
	room_size = dest_room.size
	grid_position = info["local_cell"]
	elevation = float(info["surface_elevation"])
	world.set_primary_room(dest_room.room_coordinates)
	world.save_room_state(previous_room)
	var to_screen := _screen_position_for_cell(grid_position, elevation)
	authoritative_state_changed.emit()
	room_transition_active = true
	var played := _play_move(from_screen, to_screen, previous_elevation, elevation)
	if not _is_moving:
		room_transition_active = false
	return played

## Attempts an interactive (non-spatial) connection transition. entry is
## the Dictionary returned by RoomWorld.find_interactive_entry. Returns
## false — leaving the player in place — when the destination is missing,
## out of bounds, or blocked.
func _try_connection_transition(entry: Dictionary, from_screen: Vector2, from_elevation: float) -> bool:
	var world := _room_world()
	if world == null or room == null:
		return false
	var dest_room := world.get_room(entry["room_id"]) as Room
	if dest_room == null:
		return false
	var dest_local: Vector2i = entry["cell"]
	if not dest_room.has_footprint_cell(dest_local):
		return false
	world.ensure_room_loaded(dest_room)
	var surface := 0.0
	var dest_layer := dest_room.block_layer
	if dest_layer != null:
		surface = dest_layer.get_surface_elevation(dest_local)
	if absf(surface - elevation) > max_step_height + 0.001:
		return false
	if dest_layer != null and not (dest_layer.can_actor_stand(dest_local, surface, height_units) and dest_layer.is_standable_surface(dest_local, surface)):
		return false
	var previous_room := room
	var previous_elevation := from_elevation
	room = dest_room
	block_layer = dest_room.block_layer
	room_size = dest_room.size
	grid_position = dest_local
	elevation = surface
	world.set_primary_room(dest_room.room_coordinates)
	world.save_room_state(previous_room)
	var to_screen := _screen_position_for_cell(grid_position, elevation)
	authoritative_state_changed.emit()
	room_transition_active = true
	var played := _play_move(from_screen, to_screen, previous_elevation, elevation)
	if not _is_moving:
		room_transition_active = false
	return played

func _start_move(direction: Vector2i, chained := false) -> bool:
	_chain_pending = chained
	if _world_ui_blocked():
		return false
	var target := grid_position + direction
	if not _inside_room_bounds(target):
		return _start_room_transition(direction)
	if not can_move_to(target):
		return false
	_set_facing(direction)
	# The move intent is only reported once it actually starts —
	# request_move() buffers during a step, and _finish_move re-enters
	# here, so this emits exactly once per executed step.
	move_requested.emit(direction)

	var from_screen := position
	var from_elevation := elevation
	var target_elevation := movement_elevation_for(target)
	grid_position = target
	elevation = target_elevation
	# Interactive room connections trigger on entering their source cell.
	# If the transition fails validation the player simply stays on the cell.
	var world := _room_world()
	if world != null and room != null:
		var entry := world.find_interactive_entry(room.room_coordinates, target)
		if not entry.is_empty() and _try_connection_transition(entry, from_screen, from_elevation):
			return true
	var to_screen := _screen_position_for_cell(target, target_elevation)
	authoritative_state_changed.emit()
	var played := _play_move(from_screen, to_screen, from_elevation, target_elevation)
	# The step onto the cell is committed — now check for a floor
	# portal. Interactive connections were already consulted above;
	# placement rules keep the two from sharing a cell.
	_trigger_floor_portal(target)
	return played

## Floor portal trigger: after a successful in-room step, asks the
## FloorManager whether the stepped-on global cell hosts a portal on
## the ACTIVE floor and, when it does, schedules the normal
## FloorManager.switch_floor after a short delay so the step
## animation plays first. Guards:
##   - only the bound room_world (the active floor's world) is
##     eligible — bodies on runtime/secondary worlds never trigger;
##   - multiplayer CLIENTS route through
##     MultiplayerManager.request_portal_transition instead of a
##     local switch_floor — the server re-validates the portal
##     against the peer's authoritative floor and body position;
##   - dedicated-server bodies are authoritative proxies driven by
##     client move RPCs — they never self-transition (their floor
##     changes only inside _handle_floor_transition);
##   - the destination must still be a registered floor, else the
##     cell behaves like ordinary floor;
##   - _floor_portal_pending prevents retriggering during the delay.
func _trigger_floor_portal(local_cell: Vector2i) -> void:
	if _floor_portal_pending or room == null:
		return
	var world := _room_world()
	if world == null:
		return
	var floor_manager := _floor_manager()
	if floor_manager == null or floor_manager.active_floor == null:
		return
	var mm := _multiplayer_manager()
	if mm != null and mm.mode == MultiplayerManager.Mode.SERVER:
		return
	var mp_client := mm != null and mm.mode == MultiplayerManager.Mode.CLIENT
	if not mp_client and floor_manager.structural_edits_readonly():
		return
	# Only the bound world hosts the active floor; runtime worlds
	# (multiplayer secondary floors) are out of scope for P1.
	if world != floor_manager.room_world:
		return
	var world_cell := room.world_cell_coordinates(local_cell)
	var portal := floor_manager.portal_at(world_cell)
	if portal == null:
		return
	var destination := portal.destination_floor_id
	if floor_manager.get_floor(destination) == null:
		# Stale portal (destination floor deleted outside the prune
		# path): preserve normal movement rather than fail loudly on
		# every step.
		return
	_floor_portal_pending = true
	var stepped_room := room
	# The delay must cover the step animation that just started, or the
	# floor switch cuts the glide tween short and place_at visibly
	# snaps the sprite the remaining fraction of a cell.
	get_tree().create_timer(maxf(floor_portal_delay, move_duration)).timeout.connect(
		_on_floor_portal_delay_elapsed.bind(world_cell, stepped_room))

## Deferred portal activation: fires after the step animation delay.
## Cancels when the player no longer stands in the room instance the
## portal was triggered from (a floor switch or room teardown already
## moved them); otherwise re-resolves the portal (it may have been
## deleted during the delay) and either performs the standard
## single-player floor transition or asks the server to perform the
## authoritative multiplayer one.
func _on_floor_portal_delay_elapsed(world_cell: Vector2i, stepped_room: Room) -> void:
	_floor_portal_pending = false
	if not is_inside_tree() or not is_instance_valid(stepped_room) \
			or room != stepped_room:
		return
	var floor_manager := _floor_manager()
	if floor_manager == null:
		return
	var portal := floor_manager.portal_at(world_cell)
	if portal == null:
		return
	var destination := portal.destination_floor_id
	if floor_manager.get_floor(destination) == null:
		return
	var mm := _multiplayer_manager()
	if mm != null and mm.mode == MultiplayerManager.Mode.CLIENT:
		# Server-authoritative path: the server re-validates the
		# portal against this peer's floor and body position and
		# derives the destination itself. A refused request just
		# leaves the player standing on the portal cell. The local
		# TransitionOverlay picks up transition_requested /
		# transition_result for the fade.
		mm.request_portal_transition(world_cell)
		return
	# Single-player: at <1x overview zoom, glide the camera onto the
	# avatar before the slide plays. Re-entry re-validates the portal
	# and room, so a player who moved on cancels cleanly.
	var camera := _world_camera()
	if camera != null and camera.defer_until_recentered(
			_on_floor_portal_delay_elapsed.bind(world_cell, stepped_room)):
		return
	# Single-player: run the switch under the transition slide when
	# the overlay exists (it also locks input while it plays); fall
	# back to a bare switch otherwise. A portal with an arrival cell
	# (e.g. another portal for chains) lands there via switch_floor_at.
	var do_switch := func() -> bool:
		if portal.has_destination_cell():
			return floor_manager.switch_floor_at(destination,
				portal.destination_world_cell)
		return floor_manager.switch_floor(destination)
	var overlay := _transition_overlay()
	if overlay != null:
		if not bool(overlay.play_transition(do_switch)):
			push_warning("Player: floor portal transition to '%s' failed; player stays put." % destination)
		return
	if not do_switch.call():
		push_warning("Player: floor portal transition to '%s' failed; player stays put." % destination)

func _multiplayer_manager() -> MultiplayerManager:
	if not is_inside_tree():
		return null
	return get_tree().get_first_node_in_group(&"multiplayer_manager") as MultiplayerManager

func _transition_overlay() -> TransitionOverlay:
	if not is_inside_tree():
		return null
	return get_tree().get_first_node_in_group(&"transition_overlay") as TransitionOverlay

func _floor_manager() -> FloorManager:
	if not is_inside_tree():
		return null
	return get_tree().get_first_node_in_group(&"floor_managers") as FloorManager

## The active WorldCamera, when one is driving this viewport.
func _world_camera() -> WorldCamera:
	if not is_inside_tree():
		return null
	return get_viewport().get_camera_2d() as WorldCamera

func _play_move(from_screen: Vector2, to_screen: Vector2, from_elevation: float, to_elevation: float) -> bool:
	_move_linear = _chain_pending
	_chain_pending = false
	if move_duration <= 0.0 or grid == null:
		position = to_screen
		_move_to = to_screen
		_update_depth()
		_is_moving = false
		return true

	_move_direction = facing_direction
	_is_moving = true
	_move_elapsed = 0.0
	_move_from = from_screen
	_move_to = to_screen
	_move_elev_from = from_elevation
	_move_elev_to = to_elevation
	z_index = _depth_for_screen_position(_depth_sample_position(position), _move_elev_from)
	_update_facing_animation()
	return true

func _process(delta: float) -> void:
	_update_mouse_hide()
	_update_held_movement()
	if not _is_moving:
		return
	_move_elapsed += delta
	var duration := _active_move_duration if _active_move_duration > 0.0 else move_duration
	var t := clampf(_move_elapsed / duration, 0.0, 1.0)
	# Chained held-key steps run linear (constant cell speed); isolated
	# steps keep the smoothstep ease so taps accelerate/decelerate.
	var eased := t if _move_linear else t * t * (3.0 - 2.0 * t)
	position = _move_from.lerp(_move_to, eased)
	# Whole-sprite hop: peaks mid-step, zero at both ends — reads as
	# a small bound per cell and stays seamless across chained steps.
	if visual != null and visual.sprite_frames != null:
		var bob := -WALK_BOB_PX * sin(t * PI)
		visual.position.y = _visual_base_y \
			+ _animation_y_offset(visual.animation) + bob
	var visual_elevation := lerpf(_move_elev_from, _move_elev_to, eased)
	z_index = _depth_for_screen_position(_depth_sample_position(position), visual_elevation)
	if t >= 1.0:
		_finish_move()

func _finish_move() -> void:
	position = _move_to
	_update_depth()
	_is_moving = false
	room_transition_active = false
	_update_facing_animation()
	# Combat path: pop the next queued step instead of buffered input.
	# grid_position/elevation were already committed per step, so the
	# logical cell always matches the cell being walked into.
	if not _combat_steps.is_empty():
		_start_combat_step()
		return
	if combat_move_active:
		combat_move_active = false
		_active_move_duration = 0.0
	if not buffer_movement_input or _buffered_direction == Vector2i.ZERO:
		_buffered_direction = Vector2i.ZERO
		return
	var direction := _buffered_direction
	_buffered_direction = Vector2i.ZERO
	_start_move(direction, true)

func _unhandled_key_input(event: InputEvent) -> void:
	if network_remote:
		return
	if _world_ui_blocked():
		# Keep _held_moves: keys held through a transition (floor
		# portal, floor switch) must resume moving in that direction
		# once the lock releases. _update_held_movement prunes keys
		# that are no longer physically pressed once unblocked.
		_buffered_direction = Vector2i.ZERO
		return
	if not (event is InputEventKey):
		return
	var key_event := event as InputEventKey
	var direction := _direction_from_key(key_event.physical_keycode)
	if direction == Vector2i.ZERO:
		return
	if key_event.pressed:
		if key_event.echo:
			return
		request_move(direction)
		_held_moves.erase(key_event.physical_keycode)
		_held_moves[key_event.physical_keycode] = Time.get_ticks_msec()
	else:
		_held_moves.erase(key_event.physical_keycode)

## Queues a validated combat path for animated walking. steps is an
## Array of {cell: Vector2i (room-local), elev: float} EXCLUDING the
## current cell, in order. Each step commits grid_position/elevation
## immediately (logical) while _play_move tweens the sprite — the
## same convention exploration movement uses. combat_move_active
## covers the whole path, not just the in-flight step.
func start_combat_path(steps: Array) -> void:
	if steps.is_empty():
		return
	if _is_moving:
		_cancel_movement()
	_combat_steps.clear()
	for step in steps:
		_combat_steps.append(step)
	combat_move_active = true
	_start_combat_step()

func _start_combat_step() -> void:
	if _combat_steps.is_empty():
		return
	var step: Dictionary = _combat_steps.pop_front()
	var cell: Vector2i = step.get("cell", grid_position)
	var direction := cell - grid_position
	if _is_cardinal_direction(direction):
		_set_facing(direction)
	var from_screen := position
	var from_elevation := elevation
	grid_position = cell
	elevation = float(step.get("elev", elevation))
	# Linear (constant-speed) steps, same as held-key chains, so a
	# multi-cell path doesn't pulse per cell.
	_chain_pending = true
	_active_move_duration = maxf(combat_move_duration, 0.01)
	_play_move(from_screen, _screen_position_for_cell(cell, elevation),
		from_elevation, elevation)
	# _play_move can snap instantly (zero duration / no grid): drain
	# the step immediately or combat_move_active would stick.
	if not _is_moving:
		_finish_move()

func _update_held_movement() -> void:
	if network_remote or _held_moves.is_empty() or _world_ui_blocked():
		return
	var now := Time.get_ticks_msec()
	var direction := Vector2i.ZERO
	for keycode in _held_moves.keys():
		if not Input.is_physical_key_pressed(keycode):
			_held_moves.erase(keycode)
		elif now - int(_held_moves[keycode]) >= int(hold_repeat_delay * 1000.0):
			direction = _direction_from_key(keycode)
	if direction == Vector2i.ZERO:
		return
	request_move(direction)

func _direction_from_key(keycode: Key) -> Vector2i:
	match keycode:
		KEY_W, KEY_UP:
			return Vector2i(0, -1)
		KEY_S, KEY_DOWN:
			return Vector2i(0, 1)
		KEY_D, KEY_RIGHT:
			return Vector2i(1, 0)
		KEY_A, KEY_LEFT:
			return Vector2i(-1, 0)
	return Vector2i.ZERO

## Hides the OS cursor while keyboard-moving in normal mode and the
## mouse has been still for MOUSE_IDLE_HIDE_MS; any mouse motion (or
## leaving normal mode) restores it. Polls the cursor position rather
## than input events so it works even when the pointer sits over UI.
func _update_mouse_hide() -> void:
	if network_remote:
		return
	var now := Time.get_ticks_msec()
	# Screen-space position, not world: the camera follows the player,
	# so the world point under a stationary cursor drifts every frame
	# and would fake motion forever.
	var mouse_pos := get_viewport().get_mouse_position()
	# 0.5px deadzone so sub-pixel jitter doesn't count as motion.
	if not _mouse_pos_valid \
			or mouse_pos.distance_squared_to(_last_mouse_pos) > 0.25:
		_mouse_pos_valid = true
		_last_mouse_pos = mouse_pos
		_last_mouse_motion_msec = now
		_set_mouse_hidden(false)
	var normal := _normal_cursor_mode()
	var combat := _combat_cursor_mode()
	var hide_ctx := normal or combat
	var kb_moving := false
	if normal:
		kb_moving = not _held_moves.is_empty()
	elif combat:
		# Combat steps are key-echoes through CombatManager, not
		# _held_moves — poll the physical keys directly.
		kb_moving = Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_A) \
			or Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_D) \
			or Input.is_key_pressed(KEY_UP) or Input.is_key_pressed(KEY_DOWN) \
			or Input.is_key_pressed(KEY_LEFT) or Input.is_key_pressed(KEY_RIGHT)
	if mouse_hidden:
		if not hide_ctx:
			_set_mouse_hidden(false)
	elif kb_moving and now - _last_mouse_motion_msec >= MOUSE_IDLE_HIDE_MS:
		_set_mouse_hidden(true)

## "Normal mode" for cursor auto-hide: no modal world UI, no combat,
## and not Build/Construction Mode (its ghost needs the pointer).
func _normal_cursor_mode() -> bool:
	if _world_ui_blocked():
		return false
	var controller := get_tree().get_first_node_in_group(&"block_placement_controller") as BlockPlacementController
	return controller == null or not controller.construction_mode

## Combat counts as a hide context on the player's turn: WASD/arrows
## step cells through CombatManager (echo input, not _held_moves),
## so the same idle-hide applies mid-battle. Off-turn or between
## encounters the cursor stays available for hover targeting.
func _combat_cursor_mode() -> bool:
	var manager := get_tree().get_first_node_in_group(&"combat_managers") as CombatManager
	return manager != null and manager.session != null \
		and manager.player_turn_active()

func _set_mouse_hidden(value: bool) -> void:
	if mouse_hidden == value:
		return
	mouse_hidden = value
	Input.mouse_mode = Input.MOUSE_MODE_HIDDEN if value else Input.MOUSE_MODE_VISIBLE

func _exit_tree() -> void:
	if mouse_hidden:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

## Swaps the visible character set at runtime. new_root is a catalog
## character root ("res://Assets/Characters/<race>/<variant>"); all
## four rotation sprites must exist or the swap is refused. Walk
## cycles rebuild from <root>/animations/Walking/ — east directions
## fall back to horizontally mirrored west frames when their folders
## are absent, so a variant only needs south-west/north-west art.
func set_character(new_root: String) -> bool:
	if new_root.is_empty() or new_root == character_root:
		return new_root == character_root
	var rotations := _load_rotations(new_root)
	if rotations.size() != AvatarCatalog.ROTATION_FILES.size():
		push_warning("Player.set_character: '%s' is missing rotation sprites; swap refused." % new_root)
		return false
	character_root = new_root
	for dir_name in rotations:
		set(AvatarCatalog.ROTATION_FILES[dir_name], rotations[dir_name])
	if not is_node_ready():
		return true
	if visual != null:
		visual.sprite_frames = SpriteFrames.new()
	_ensure_sprite_frames()
	_update_visual_metrics()
	return true

func _load_rotations(root_path: String) -> Dictionary:
	var rotations := {}
	for dir_name in AvatarCatalog.ROTATION_FILES:
		var path := "%s/rotations/%s.png" % [root_path, dir_name]
		# exists() guard: load() logs an engine error per missing file.
		if not ResourceLoader.exists(path):
			continue
		var texture := load(path) as Texture2D
		if texture != null:
			rotations[dir_name] = texture
	return rotations

func _ensure_sprite_frames() -> void:
	if visual == null:
		return
	if visual.sprite_frames == null:
		visual.sprite_frames = SpriteFrames.new()
	if _has_directional_textures():
		_ensure_directional_animations(visual.sprite_frames)
		_ensure_walk_animations(visual.sprite_frames)
		_ensure_action_animations(visual.sprite_frames)
	elif visual.sprite_frames.get_frame_count(&"idle") == 0 and sprite_texture != null:
		if not visual.sprite_frames.has_animation(&"idle"):
			visual.sprite_frames.add_animation(&"idle")
		visual.sprite_frames.add_frame(&"idle", sprite_texture)
	_update_facing_animation()
	visual.texture_filter = CanvasItem.TEXTURE_FILTER_PARENT_NODE

func _has_directional_textures() -> bool:
	return sprite_down_right != null and sprite_up_left != null and sprite_down_left != null and sprite_up_right != null

func _ensure_directional_animations(frames: SpriteFrames) -> void:
	var animations := {
		&"idle_down_right": sprite_down_right,
		&"idle_up_left": sprite_up_left,
		&"idle_down_left": sprite_down_left,
		&"idle_up_right": sprite_up_right,
	}
	for animation in animations:
		if not frames.has_animation(animation):
			frames.add_animation(animation)
		if frames.get_frame_count(animation) == 0:
			frames.add_frame(animation, animations[animation])
		frames.set_animation_speed(animation, 1.0)
		frames.set_animation_loop(animation, true)

## Grid direction → walk-cycle folder name under
## <character_root>/animations/Walking/: (0,1) = screen down-left =
## south-west, (1,0) = screen down-right = south-east, (-1,0) = screen
## up-left = north-west, (0,-1) = screen up-right = north-east. The
## east folders hold horizontally mirrored west frames.
const WALK_ANIMATION_DIRS := {
	Vector2i(0, 1): "south-west",
	Vector2i(1, 0): "south-east",
	Vector2i(-1, 0): "north-west",
	Vector2i(0, -1): "north-east",
}

func _walk_dir_path(direction: Vector2i) -> String:
	return "%s/animations/Walking/%s" % [character_root, WALK_ANIMATION_DIRS[direction]]

## East walk folders hold horizontally mirrored west frames when the
## artist only ships west art; variants may also omit them entirely,
## in which case the west cycle is flipped at load time. Real east
## files always win when present.
const MIRRORED_WALK_DIRS := {
	"south-east": "south-west",
	"north-east": "north-west",
}

func _walk_frames_for(direction: Vector2i) -> Array[Texture2D]:
	var dir_name: String = WALK_ANIMATION_DIRS[direction]
	var textures := _load_walk_frames(_walk_dir_path(direction))
	if not textures.is_empty():
		return textures
	var mirror := String(MIRRORED_WALK_DIRS.get(dir_name, ""))
	if mirror.is_empty():
		return []
	var source := _load_walk_frames("%s/animations/Walking/%s" % [character_root, mirror])
	var flipped: Array[Texture2D] = []
	for texture in source:
		flipped.append(_flip_texture_horizontal(texture))
	return flipped

## Runtime horizontal mirror for west-only walk art. Mipmaps are
## regenerated so 0.5x overview filtering still applies; real east
## PNGs on disk are preferred whenever they exist.
func _flip_texture_horizontal(texture: Texture2D) -> Texture2D:
	var image := texture.get_image()
	if image == null:
		return texture
	image.flip_x()
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)

func _ensure_walk_animations(frames: SpriteFrames) -> void:
	_walk_ground_offsets.clear()
	_feet_center_offsets.clear()
	for direction in WALK_ANIMATION_DIRS:
		var textures := _walk_frames_for(direction)
		if textures.is_empty():
			continue
		var animation := _walk_animation_name(direction)
		if frames.has_animation(animation):
			frames.remove_animation(animation)
		frames.add_animation(animation)
		for texture in textures:
			frames.add_frame(animation, texture)
		frames.set_animation_loop(animation, true)
		# One full cycle per two cell-steps reads as a natural stride.
		frames.set_animation_speed(animation, textures.size() / maxf(move_duration * 2.0, 0.01))
		var offset := _walk_ground_offset(direction, textures)
		if offset != 0.0:
			_walk_ground_offsets[animation] = offset

func _load_walk_frames(dir_path: String) -> Array[Texture2D]:
	var all: Array[Texture2D] = []
	for i in 32:
		var path := "%s/frame_%03d.png" % [dir_path, i]
		if not ResourceLoader.exists(path):
			break
		var texture := load(path) as Texture2D
		if texture == null:
			break
		all.append(texture)
	# Experiment knob: sample evenly across the cycle so a reduced
	# count keeps the full stride instead of truncating it.
	if walk_frame_count <= 0 or all.size() <= walk_frame_count:
		return all
	var picked: Array[Texture2D] = []
	for i in walk_frame_count:
		picked.append(all[floori(float(i) * all.size() / float(walk_frame_count))])
	return picked

## Authored clip folders under <root>/animations/. The black cat
## ships Idle/Attack/Attacked/Death; other avatars simply lack the
## folders and keep static rotation idles with no action clips.
const ACTION_ANIMATION_FOLDERS := {
	"attack": "Attack",
	"attacked": "Attacked",
	"idle": "Idle",
	"winning": "Winning Pose",
}
const ACTION_FPS := 12.0
## Hit-reaction clips play faster than attack swings — a flinch
## should snap, not swing.
const ATTACKED_FPS := 16.0
const DEATH_FPS := 10.0
## Victory pose plays at half the attack swing rate — it's a held
## celebration beat, not a strike.
const WINNING_FPS := 6.0
## Idle loop fps — slow breathe/bounce like the enemy pack.
const IDLE_FPS := 8.0
## Feet anchor: px BELOW the cell diamond's center (bottom vertex is
## tile_height*0.5 = 16). 0 = dead center; raise/lower to taste.
const FEET_ANCHOR_DROP := 6.0
## Height above the feet line the camera centers on. World-space px,
## so it scales with zoom automatically.
const CAMERA_FACE_HEIGHT := 40.0
## Horizontal nudge (px, positive = right) applied on top of the
## auto-measured foot-center correction — same manual-tweak role as
## FEET_ANCHOR_DROP but for the sideways axis.
const FEET_ANCHOR_SHIFT_X := -4.0
## Whole-sprite hop applied to the visual while a step plays —
## peaks mid-step, zero at both ends so chained steps stay seamless.
const WALK_BOB_PX := 1.8

## Plain frame loader — unlike _load_walk_frames it never samples
## down via walk_frame_count (that knob is walk-cycle-only).
func _load_clip_frames(dir_path: String) -> Array[Texture2D]:
	var all: Array[Texture2D] = []
	for i in 32:
		var path := "%s/frame_%03d.png" % [dir_path, i]
		if not ResourceLoader.exists(path):
			break
		var texture := load(path) as Texture2D
		if texture == null:
			break
		all.append(texture)
	return all

## Clip frames for an action prefix in a grid direction. East facings
## fall back to horizontally mirrored west frames — same rule as the
## walk cycles (only west dirs ship on disk).
func _action_frames_for(prefix: String, direction: Vector2i) -> Array[Texture2D]:
	var folder := String(ACTION_ANIMATION_FOLDERS.get(prefix, ""))
	if folder.is_empty() or not WALK_ANIMATION_DIRS.has(direction):
		return []
	var dir_name: String = WALK_ANIMATION_DIRS[direction]
	var textures := _load_clip_frames("%s/animations/%s/%s" % [character_root, folder, dir_name])
	if not textures.is_empty():
		return textures
	var mirror := String(MIRRORED_WALK_DIRS.get(dir_name, ""))
	if mirror.is_empty():
		return []
	var source := _load_clip_frames("%s/animations/%s/%s" % [character_root, folder, mirror])
	var flipped: Array[Texture2D] = []
	for texture in source:
		flipped.append(_flip_texture_horizontal(texture))
	return flipped

## Upgrades the static rotation idles to the authored Idle loops and
## registers one-shot attack/attacked clips per facing plus a single
## death clip. Runs after _ensure_directional/_walk_animations so the
## idle_* names it rewrites already exist.
func _ensure_action_animations(frames: SpriteFrames) -> void:
	_action_ground_offsets.clear()
	_feet_center_offsets.clear()
	for direction in WALK_ANIMATION_DIRS:
		var idle_frames := _action_frames_for("idle", direction)
		if idle_frames.is_empty():
			continue
		var animation := _animation_for_direction(direction)
		if frames.has_animation(animation):
			frames.remove_animation(animation)
		frames.add_animation(animation)
		for texture in idle_frames:
			frames.add_frame(animation, texture)
		frames.set_animation_loop(animation, true)
		frames.set_animation_speed(animation, IDLE_FPS)
	for prefix in [&"attack", &"attacked", &"winning"]:
		for direction in WALK_ANIMATION_DIRS:
			var textures := _action_frames_for(String(prefix), direction)
			if textures.is_empty():
				continue
			var animation := StringName("%s_%s" % [prefix, WALK_ANIMATION_DIRS[direction]])
			if frames.has_animation(animation):
				frames.remove_animation(animation)
			frames.add_animation(animation)
			for texture in textures:
				frames.add_frame(animation, texture)
			frames.set_animation_loop(animation, false)
			frames.set_animation_speed(animation,
				ATTACKED_FPS if prefix == &"attacked"
				else WINNING_FPS if prefix == &"winning"
				else ACTION_FPS)
			var offset := _clip_ground_offset(_idle_texture_for(direction), textures)
			if offset != 0.0:
				_action_ground_offsets[animation] = offset
	# Death ships a single facing; every direction reuses it.
	var death := _load_clip_frames("%s/animations/Death/south-west" % character_root)
	if not death.is_empty():
		if frames.has_animation(&"death"):
			frames.remove_animation(&"death")
		frames.add_animation(&"death")
		for texture in death:
			frames.add_frame(&"death", texture)
		frames.set_animation_loop(&"death", false)
		frames.set_animation_speed(&"death", DEATH_FPS)
		var offset := _clip_ground_offset(_idle_texture_for(Vector2i(0, 1)), death)
		if offset != 0.0:
			_action_ground_offsets[&"death"] = offset

func _walk_animation_name(direction: Vector2i) -> StringName:
	return StringName("walk_%s" % WALK_ANIMATION_DIRS[direction].get_file())

func _walk_animation_for(direction: Vector2i) -> StringName:
	if WALK_ANIMATION_DIRS.has(direction):
		return _walk_animation_name(direction)
	return &""

## Vertical offset needed so walk frames stand on the same ground
## line as the idle sprites. The visual anchor math assumes the idle
## sprite proportions; walk frames are shorter and reserve the bottom
## of the canvas for the implied cell tile, which lifts the feet.
## Measured from pixels: align the lowest foot of the contact frames
## with the idle sprite's foot line.
func _walk_ground_offset(direction: Vector2i, textures: Array[Texture2D]) -> float:
	return _clip_ground_offset(_idle_texture_for(direction), textures)

## Vertical offset aligning a clip's feet to the idle sprite's foot
## line: the idle frame height centers the sprite, then the lowest
## opaque pixel of each clip is matched against the idle's.
func _clip_ground_offset(idle: Texture2D, textures: Array) -> float:
	if idle == null or textures.is_empty():
		return 0.0
	var idle_margin := _sprite_bottom_margin(idle)
	var clip_margin := INF
	var clip_height := 0.0
	for texture in textures:
		clip_margin = minf(clip_margin, _sprite_bottom_margin(texture))
		clip_height = maxf(clip_height, float(texture.get_height()))
	if clip_margin == INF or idle_margin == 0.0:
		return 0.0
	return (idle.get_height() - clip_height) * 0.5 + (clip_margin - idle_margin)

## Pixels between the sprite's bottom edge and its lowest opaque
## pixel — the "air" under the feet.
func _sprite_bottom_margin(texture: Texture2D) -> float:
	var image := texture.get_image()
	if image == null:
		return 0.0
	var height := image.get_height()
	var width := image.get_width()
	for y in range(height - 1, -1, -1):
		for x in range(width):
			if image.get_pixel(x, y).a > 0.05:
				return float(height - y)
	return 0.0

## Horizontal correction so the foot line's pixel center lands on the
## sprite's horizontal center: scans the same lowest opaque row as
## _sprite_bottom_margin and returns canvas_center - foot_center
## (negative when the art's feet sit right of center → shift left).
func _sprite_feet_center_offset(texture: Texture2D) -> float:
	var image := texture.get_image()
	if image == null:
		return 0.0
	var height := image.get_height()
	var width := image.get_width()
	var foot_y := -1
	for y in range(height - 1, -1, -1):
		for x in range(width):
			if image.get_pixel(x, y).a > 0.05:
				foot_y = y
				break
		if foot_y >= 0:
			break
	if foot_y < 0:
		return 0.0
	# Union the lowest 4 content rows — a lone bottom row can be an
	# asymmetric blob tip (the slime's), not the contact patch.
	var fx0 := width
	var fx1 := -1
	for y in range(maxi(0, foot_y - 3), foot_y + 1):
		for x in range(width):
			if image.get_pixel(x, y).a > 0.05:
				if x < fx0:
					fx0 = x
				if x > fx1:
					fx1 = x
	return width * 0.5 - (fx0 + fx1 + 1) * 0.5

## X position for the visual child: per-facing foot-center correction
## measured lazily from the canonical idle texture and cached.
func _visual_anchor_x() -> float:
	if not _feet_center_offsets.has(facing_direction):
		var idle := _idle_texture_for(facing_direction)
		_feet_center_offsets[facing_direction] = \
			_sprite_feet_center_offset(idle) if idle != null else 0.0
	return float(_feet_center_offsets[facing_direction]) + FEET_ANCHOR_SHIFT_X

func _idle_texture_for(direction: Vector2i) -> Texture2D:
	match direction:
		Vector2i(1, 0):
			return sprite_down_right
		Vector2i(-1, 0):
			return sprite_up_left
		Vector2i(0, 1):
			return sprite_down_left
		Vector2i(0, -1):
			return sprite_up_right
	return null

func _is_cardinal_direction(direction: Vector2i) -> bool:
	return direction == Vector2i(1, 0) or direction == Vector2i(-1, 0) or direction == Vector2i(0, 1) or direction == Vector2i(0, -1)

func _set_facing(direction: Vector2i) -> void:
	if not _is_cardinal_direction(direction):
		return
	facing_direction = direction
	_update_facing_animation()

func _animation_for_direction(direction: Vector2i) -> StringName:
	match direction:
		Vector2i(1, 0):
			return &"idle_down_right"
		Vector2i(-1, 0):
			return &"idle_up_left"
		Vector2i(0, 1):
			return &"idle_down_left"
		Vector2i(0, -1):
			return &"idle_up_right"
	return &"idle_down_right"

# ------------------------------------------------------------------
# Combat action clips (cosmetic — CombatManager drives the calls)
# ------------------------------------------------------------------

## South-west idle sprite for UI portraits (combat turn-order
## roster) — a static frame, not whatever the sprite is currently
## playing. Null when the avatar has no SW art.
func portrait_texture() -> Texture2D:
	return _idle_texture_for(Vector2i(0, 1))

## One-shot clips for combat feedback. Missing clips (avatars without
## the animation folders) no-op so older characters are unaffected.
func play_attack() -> void:
	_play_action(&"attack")

func play_attacked() -> void:
	_play_action(&"attacked")

## Death clip: plays once, then _on_animation_finished returns the
## sprite to idle — prototype mercy, there is no respawn yet.
func play_death() -> void:
	_play_action(&"death")

## Victory pose: always the FRONT (south-west) clip regardless of
## facing — plays once, then animation_finished hands the sprite
## back to idle. No-ops for avatars without a "Winning Pose" folder.
func play_winning() -> void:
	var anim := StringName("winning_south-west")
	if visual == null or visual.sprite_frames == null \
			or not visual.sprite_frames.has_animation(anim):
		return
	visual.animation = anim
	visual.play(anim)
	visual.position.x = _visual_anchor_x()
	visual.position.y = _visual_base_y + _animation_y_offset(anim)

func _action_anim_for(prefix: StringName) -> StringName:
	if prefix == &"death":
		return &"death"
	var dir_name := String(WALK_ANIMATION_DIRS.get(facing_direction, ""))
	if dir_name.is_empty():
		return &""
	return StringName("%s_%s" % [prefix, dir_name])

func _play_action(prefix: StringName) -> void:
	var anim := _action_anim_for(prefix)
	if anim == &"" or visual == null or visual.sprite_frames == null:
		return
	if not visual.sprite_frames.has_animation(anim):
		return
	visual.animation = anim
	visual.play(anim)
	visual.position.x = _visual_anchor_x()
	visual.position.y = _visual_base_y + _animation_y_offset(anim)

## One-shot action clips are non-looping; when one finishes, hand the
## sprite back to the regular idle/walk selection.
func _on_animation_finished() -> void:
	var anim := visual.animation
	var clip := String(anim)
	if clip.begins_with("attack_") or clip.begins_with("attacked_") \
			or clip.begins_with("winning_") or anim == &"death":
		_update_facing_animation()

func _update_facing_animation() -> void:
	if visual == null or visual.sprite_frames == null:
		return
	var animation := _animation_for_direction(facing_direction)
	if _is_moving:
		var walk := _walk_animation_for(_move_direction)
		if visual.sprite_frames.has_animation(walk):
			animation = walk
	if not visual.sprite_frames.has_animation(animation):
		animation = &"idle"
	if not visual.sprite_frames.has_animation(animation):
		return
	# Re-playing the same animation every step would restart the cycle
	# each cell — only switch when the target actually changed.
	if visual.animation != animation or not visual.is_playing():
		visual.animation = animation
		visual.play(animation)
	visual.position.x = _visual_anchor_x()
	visual.position.y = _visual_base_y + _animation_y_offset(animation)

func _configure_collision() -> void:
	if collision_shape == null:
		return
	if collision_shape.shape == null or not (collision_shape.shape is ConvexPolygonShape2D):
		collision_shape.shape = ConvexPolygonShape2D.new()
	var tile_size := _tile_size()
	var half_width := tile_size.x * 0.5
	var half_height := tile_size.y * 0.5
	(collision_shape.shape as ConvexPolygonShape2D).points = PackedVector2Array([
		Vector2(0.0, -half_height),
		Vector2(half_width, 0.0),
		Vector2(0.0, half_height),
		Vector2(-half_width, 0.0),
	])

func _update_visual_metrics() -> void:
	if visual == null:
		return
	var base_height := _base_sprite_height()
	visual.scale = Vector2.ONE
	_visual_base_y = -base_height * 0.5 + _visual_ground_offset()
	visual.position = Vector2(_visual_anchor_x(), _visual_base_y + _animation_y_offset(visual.animation))

func _animation_y_offset(animation: StringName) -> float:
	var offset := float(_walk_ground_offsets.get(animation, 0.0))
	if offset == 0.0:
		offset = float(_action_ground_offsets.get(animation, 0.0))
	return offset

func _base_sprite_height() -> float:
	if visual == null or visual.sprite_frames == null:
		return 0.0
	# Measure the canonical rotation sprite, NOT the idle animation's
	# frame 0: authored Idle clips use taller canvases (headroom for
	# squash/bounce) which would inflate base_height and float the
	# whole sprite off the cell. All clips share the same
	# feet-from-center line, so the rotation size stays the stable
	# reference for _visual_base_y.
	var texture := _idle_texture_for(facing_direction)
	if texture == null:
		var animation := _animation_for_direction(facing_direction)
		if not visual.sprite_frames.has_animation(animation):
			animation = &"idle"
		if visual.sprite_frames.has_animation(animation):
			texture = visual.sprite_frames.get_frame_texture(animation, 0)
	if texture == null:
		return 0.0
	return texture.get_height()

func _screen_position_for_cell(cell: Vector2i, cell_elevation: float) -> Vector2:
	if grid == null:
		return position
	var world_cell := _room_world_cell(cell)
	return grid.grid_to_screen_position(Vector2(world_cell.x, world_cell.y), cell_elevation)

func _visual_ground_offset() -> float:
	# Feet anchor: the sprite's lowest opaque pixel lands FEET_ANCHOR_
	# DROP px below the cell diamond's center (grid_to_screen_position
	# is the center). The idle art's bottom margin is the air under
	# the feet — measured and cancelled here; the body extends
	# upward as usual. sprite_bottom_offset remains a manual nudge.
	var margin := 0.0
	var idle := _idle_texture_for(facing_direction)
	if idle != null:
		margin = _sprite_bottom_margin(idle)
	return FEET_ANCHOR_DROP + margin + sprite_bottom_offset

func _update_visual_position() -> void:
	if grid == null:
		return
	position = _screen_position_for_cell(grid_position, elevation)
	_update_depth()

## World-space offset from the node (cell diamond center) to the
## camera focus point — the sprite's face, ~CAMERA_FACE_HEIGHT above
## the feet line. WorldCamera adds this on top of focus_offset.
func camera_focus_offset() -> Vector2:
	var anim := visual.animation if visual != null else &""
	return Vector2(0.0, FEET_ANCHOR_DROP + sprite_bottom_offset \
		+ _animation_y_offset(anim) - CAMERA_FACE_HEIGHT)

## Depth is sampled at the feet (bottom of the cell diamond), not the
## cell anchor: while walking south the sprite's feet overlap the next
## cell's tall tiles before the anchor crosses the boundary, and those
## tiles' surface depth would cover them. The -2px keeps the sample
## inside the diamond — the exact bottom vertex ties to the diagonal
## front cell in screen_to_grid.
func _depth_sample_position(screen_position: Vector2) -> Vector2:
	return screen_position + Vector2(0.0, _tile_size().y * 0.5 - 2.0)

func _depth_for_screen_position(screen_position: Vector2, cell_elevation: float) -> int:
	if grid == null:
		return z_index
	var anchored := screen_position + Vector2(0.0, cell_elevation * grid.height_pixels_per_unit)
	var world_cell := grid.screen_to_grid(anchored)
	if block_layer != null:
		return block_layer.depth_for_cell(world_cell - block_layer.cell_origin, cell_elevation) + 1
	world_cell = grid.depth_cell(world_cell)
	return (world_cell.x + world_cell.y) * 128 + world_cell.y * 16 + int(round(cell_elevation)) + 1

func _current_depth() -> int:
	# +1 keeps the player above tiles/carpets sharing the same cell and
	# elevation; blocks in front still win by a full cell of depth.
	if block_layer != null:
		return block_layer.depth_for_cell(grid_position, elevation) + 1
	var depth_cell := grid.depth_cell(_room_world_cell(grid_position)) if room != null else grid.depth_cell(grid_position)
	return (depth_cell.x + depth_cell.y) * 128 + depth_cell.y * 16 + int(round(elevation)) + 1

func _update_depth() -> void:
	# Clamp: during floor switches the depth center can recenter while
	# block_layer still points at a room being torn down, producing
	# out-of-range values.
	z_index = clampi(_current_depth(), -4096, 4096)

func _tile_size() -> Vector2:
	if grid != null:
		return Vector2(grid.tile_width, grid.tile_height)
	return Vector2(IsoMath.TILE_WIDTH, IsoMath.TILE_HEIGHT)
