class_name WeatherFX
extends CanvasLayer

## Screen-space weather visuals driven by DayNightCycle: a pool of
## rain streaks above the world canvas (below all UI) and a lightning
## flash rect on its own higher layer so the strike reads as pure
## white light. The day/night grade lives in the room materials, so
## rain keeps its own fixed tint — cosmetic either way.
##
## Weather is only VISIBLE while the local player stands in an
## OUTDOOR room — step into a cozy/dark/building interior and the
## rain and flashes disappear (you're inside). Rooms without a spec
## count as outdoor, matching the lighting default.
##
## Everything is cosmetic and local — in multiplayer each client
## renders its own rain from the synced weather state; only the
## flash timing differs, which nobody can tell apart.

## Rain sits above the world canvas but below every UI layer;
## the flash layer inside sits at 3, still below CombatUI (5).
const RAIN_LAYER := 1
const FLASH_LAYER := 3

const MAX_DROPS := 140
const DROP_COLOR := Color(0.62, 0.72, 0.9, 0.4)
const DROP_W := 1
const DROP_H := 13
const RAIN_SPEED := 760.0
const RAIN_WIND := -90.0
const STORM_SPEED_MULT := 1.35

var _drops: Array[ColorRect] = []
var _drop_vel: Array[Vector2] = []
var _rain_root: Control
var _flash_layer: CanvasLayer
var _flash_rect: ColorRect
var _flash := 0.0
var _flash_timer := 4.0
var _storm := false
var _active_count := 0

func _ready() -> void:
	layer = RAIN_LAYER
	_rain_root = Control.new()
	_rain_root.name = "Rain"
	_rain_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rain_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_rain_root)
	for i in MAX_DROPS:
		var drop := ColorRect.new()
		drop.color = DROP_COLOR
		drop.size = Vector2(DROP_W, DROP_H)
		drop.visible = false
		drop.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_rain_root.add_child(drop)
		_drops.append(drop)
		_drop_vel.append(_new_drop_state(drop))
	_flash_layer = CanvasLayer.new()
	_flash_layer.name = "Lightning"
	_flash_layer.layer = FLASH_LAYER
	add_child(_flash_layer)
	_flash_rect = ColorRect.new()
	_flash_rect.name = "Flash"
	_flash_rect.color = Color.WHITE
	_flash_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_flash_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flash_rect.modulate.a = 0.0
	_flash_layer.add_child(_flash_rect)

## intensity 0..1+ controls how many pooled drops are active;
## storm=true speeds them up and enables the lightning timer.
func set_weather(intensity: float, storm: bool) -> void:
	_storm = storm
	_active_count = int(clampf(intensity, 0.0, 1.4) * MAX_DROPS)
	var view := _view_size()
	for i in _drops.size():
		var active := i < _active_count
		_drops[i].visible = active and _player_outdoors()
		if active and _drops[i].position == Vector2.ZERO:
			_place_drop(i, view)
	if not storm:
		_flash_timer = randf_range(4.0, 9.0)

func _process(delta: float) -> void:
	var view := _view_size()
	var outdoors := _player_outdoors()
	var speed_mult := STORM_SPEED_MULT if _storm else 1.0
	for i in _drops.size():
		var drop := _drops[i]
		# Indoors: hide every drop and park them so stepping back
		# outside resumes mid-air positions instead of reseeding.
		drop.visible = i < _active_count and outdoors
		if not drop.visible:
			continue
		var vel := _drop_vel[i]
		drop.position += vel * speed_mult * delta
		if drop.position.y > view.y + DROP_H \
				or drop.position.x < -DROP_H * 4.0:
			_place_drop(i, view)
	if _storm:
		_flash_timer -= delta
		if _flash_timer <= 0.0:
			_flash_timer = randf_range(3.5, 9.0)
			_flash = 1.0
	_flash = maxf(0.0, _flash - delta * 5.5)
	_flash_rect.modulate.a = _flash * _flash * 0.6 * (1.0 if outdoors else 0.0)

func _place_drop(index: int, view: Vector2) -> void:
	var drop := _drops[index]
	var vel := _drop_vel[index]
	vel.y = RAIN_SPEED * randf_range(0.85, 1.15)
	vel.x = RAIN_WIND * randf_range(0.8, 1.2)
	_drop_vel[index] = vel
	drop.position = Vector2(randf() * (view.x + 80.0) - 40.0,
		randf() * -view.y)

## True while the LOCAL player ("player" group — remote avatars are
## "net_avatar") stands in an outdoor room, or when there's no floor
## spec to classify (legacy worlds, fixtures). Building/cozy/dark
## rooms count as indoors: no rain, no lightning flash.
func _player_outdoors() -> bool:
	var p := get_tree().get_first_node_in_group(&"player") as Player
	if p == null or p.room == null:
		return true
	var mgr := get_tree().get_first_node_in_group(&"floor_managers") as FloorManager
	if mgr == null or mgr.active_floor == null:
		return true
	var spec := mgr.active_floor.find_room_spec(p.room.room_coordinates)
	return spec == null \
		or spec.light_type == FloorRoomSpec.LightType.OUTDOOR

func _new_drop_state(_drop: ColorRect) -> Vector2:
	return Vector2(RAIN_WIND, RAIN_SPEED)

func _view_size() -> Vector2:
	var viewport := get_viewport()
	if viewport == null:
		return Vector2(1152, 648)
	return viewport.get_visible_rect().size
