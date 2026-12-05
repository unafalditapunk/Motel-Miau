class_name DayNightCycle
extends Node

## World clock + weather. Advances game time continuously and drives
## two things every frame:
##
## 1. VISUALS — the sky grade (interpolated through GRADE_KEYS:
##    night -> dawn -> day -> dusk -> night, modulated by weather's
##    dim/desat) is pushed into every room's deemphasis ShaderMaterial
##    via RoomVisuals.set_sky_grade — outdoor rooms multiply their
##    sprites per pixel, cozy/dark rooms use their mood tint instead,
##    building rooms have no material and stay bright. WeatherFX
##    renders rain streaks and lightning.
## 2. GAMEPLAY — spawn_interval_scale / enemy_hp_scale /
##    enemy_damage_scale feed CombatManager's spawn director and
##    encounter setup. Night is dangerous: faster spawns, tankier,
##    harder-hitting enemies. Day is calm.
##
## MULTIPLAYER: the server (or standalone game) simulates; clients
## receive periodic state via MultiplayerManager._rpc_daynight_sync
## and only render. simulating is re-evaluated each frame so the
## node doesn't care about boot order.
##
## WEATHER: random-walk state machine — each state has a duration
## range, the next state is picked by weight when it expires. Debug
## access is via DebugChat (/time, /weather) — no hotkeys.

enum Weather { CLEAR, CLOUDY, RAIN, STORM }

const GROUP := &"day_night_cycles"

## Real seconds for one full 24h day. 20 minutes keeps a session
## feeling like a day without dragging.
@export var cycle_seconds := 1200.0
## Hour the clock starts at (9 = mid-morning).
@export var start_hour := 9.0
## Master switch for the gameplay scales — visuals always run.
@export var gameplay_effects := true

## Current hour 0..24 (float). Server-authoritative in multiplayer.
var time_hours := 9.0
## int-typed so synced RPC values and dict keys index cleanly;
## values are always Weather enum members.
var weather: int = Weather.CLEAR
## Seconds left on the current weather state (simulating side only).
var _weather_left := 0.0
var _weather_fx: WeatherFX
var _world_camera: Camera2D
var _room_world: RoomWorld

## Grade keyframes: {hour, top, bottom} sorted by hour; hour 24
## duplicates hour 0 so interpolation wraps cleanly.
const GRADE_KEYS := [
	{"h": 0.0, "top": Color(0.20, 0.22, 0.40), "bottom": Color(0.32, 0.34, 0.56)},
	{"h": 4.5, "top": Color(0.24, 0.26, 0.46), "bottom": Color(0.38, 0.40, 0.60)},
	{"h": 6.0, "top": Color(0.58, 0.42, 0.66), "bottom": Color(1.18, 0.72, 0.50)},
	# Daylight keys stay near-white (luma ≈ 1.0) so outdoor rooms
	# keep parity with always-bright building rooms — but they carry
	# a hue arc for variation: cool morning light, near-neutral noon,
	# golden afternoon. The gradient runs top(cool/sky)→bottom(warm
	# ground), mirroring how the night keys darken toward the top.
	# grade_vibrance (pushed per-frame) gets a small daylight floor
	# so day sprites pop instead of reading flat.
	{"h": 7.5, "top": Color(0.93, 0.95, 1.12), "bottom": Color(1.08, 1.0, 0.88)},
	{"h": 12.0, "top": Color(1.0, 1.0, 1.04), "bottom": Color(1.08, 1.02, 0.90)},
	{"h": 16.5, "top": Color(1.02, 0.95, 0.82), "bottom": Color(1.18, 1.0, 0.74)},
	{"h": 18.5, "top": Color(0.62, 0.44, 0.70), "bottom": Color(1.12, 0.66, 0.46)},
	{"h": 20.0, "top": Color(0.38, 0.32, 0.56), "bottom": Color(0.62, 0.46, 0.68)},
	{"h": 22.0, "top": Color(0.22, 0.24, 0.42), "bottom": Color(0.34, 0.36, 0.56)},
	{"h": 24.0, "top": Color(0.20, 0.22, 0.40), "bottom": Color(0.32, 0.34, 0.56)},
]

## Per-weather grade treatment: dim multiplier + desaturation pull
## toward grey + rain intensity for WeatherFX (0 = dry).
const WEATHER_GRADE := {
	Weather.CLEAR: {"dim": 1.0, "desat": 0.0, "rain": 0.0},
	Weather.CLOUDY: {"dim": 0.92, "desat": 0.22, "rain": 0.0},
	Weather.RAIN: {"dim": 0.80, "desat": 0.40, "rain": 1.0},
	Weather.STORM: {"dim": 0.65, "desat": 0.55, "rain": 1.35},
}

## Per-weather gameplay multipliers, keyed by Weather.
const WEATHER_SPAWN := {
	Weather.CLEAR: 1.0, Weather.CLOUDY: 1.1,
	Weather.RAIN: 0.8, Weather.STORM: 0.6,
}
const WEATHER_HP := {
	Weather.CLEAR: 1.0, Weather.CLOUDY: 1.0,
	Weather.RAIN: 1.1, Weather.STORM: 1.4,
}
const WEATHER_DAMAGE := {
	Weather.CLEAR: 1.0, Weather.CLOUDY: 1.0,
	Weather.RAIN: 1.15, Weather.STORM: 1.5,
}

## Weather state machine: each entry is {min, max} seconds the state
## lasts; the next pick is weighted — storm is rare.
const WEATHER_SPANS := {
	Weather.CLEAR: {"min": 90.0, "max": 240.0},
	Weather.CLOUDY: {"min": 60.0, "max": 180.0},
	Weather.RAIN: {"min": 45.0, "max": 150.0},
	Weather.STORM: {"min": 25.0, "max": 80.0},
}
const WEATHER_WEIGHTS := {
	Weather.CLEAR: 4, Weather.CLOUDY: 3, Weather.RAIN: 2, Weather.STORM: 1,
}
## Ordered members for the debug cycle key — enums aren't subscriptable.
const WEATHER_ORDER := [
	Weather.CLEAR, Weather.CLOUDY, Weather.RAIN, Weather.STORM]

func _ready() -> void:
	add_to_group(GROUP)
	time_hours = start_hour
	_weather_fx = WeatherFX.new()
	_weather_fx.name = "WeatherFX"
	add_child(_weather_fx)
	_pick_weather(true)

func _process(delta: float) -> void:
	if _simulating():
		time_hours = fmod(time_hours + delta * 24.0 / maxf(cycle_seconds, 1.0), 24.0)
		_weather_left -= delta
		if _weather_left <= 0.0:
			_advance_weather()
	_apply_visuals()

## True on standalone and dedicated/listen servers; clients only
## render synced state. Re-evaluated per frame — MultiplayerManager
## may not exist yet at _ready (bare fixtures, early boot).
func _simulating() -> bool:
	var mm := get_tree().get_first_node_in_group(&"multiplayer_manager") \
		as MultiplayerManager
	return mm == null or mm.mode != MultiplayerManager.Mode.CLIENT

# ------------------------------------------------------------------
# Phase + gameplay scales
# ------------------------------------------------------------------

## Coarse day phase for gameplay tuning and future UI.
func phase() -> StringName:
	if time_hours >= 20.0 or time_hours < 5.0:
		return &"night"
	if time_hours < 7.0:
		return &"dawn"
	if time_hours < 18.0:
		return &"day"
	return &"dusk"

func is_night() -> bool:
	return phase() == &"night"

## Spawn-director interval multiplier: calm days spawn slowly, nights
## and storms flood the floor. Storm stacks on the phase/weather
## base via the weather table below.
func spawn_interval_scale() -> float:
	if not gameplay_effects:
		return 1.0
	var phase_scale := 1.0
	match phase():
		&"day": phase_scale = 1.35
		&"dusk": phase_scale = 0.9
		&"dawn": phase_scale = 1.0
		&"night": phase_scale = 0.5
	return clampf(phase_scale * float(WEATHER_SPAWN[weather]), 0.2, 2.0)

## Enemy max-HP multiplier at encounter setup.
func enemy_hp_scale() -> float:
	if not gameplay_effects:
		return 1.0
	var phase_scale := 1.0
	match phase():
		&"night": phase_scale = 1.25
		&"dusk": phase_scale = 1.1
	return maxf(phase_scale, float(WEATHER_HP[weather]))

## Enemy outgoing-damage multiplier (applied via Combatant.damage_mult).
func enemy_damage_scale() -> float:
	if not gameplay_effects:
		return 1.0
	var phase_scale := 1.0
	match phase():
		&"night": phase_scale = 1.25
		&"dusk": phase_scale = 1.1
	return minf(phase_scale * float(WEATHER_DAMAGE[weather]), 2.0)

# ------------------------------------------------------------------
# Weather state machine
# ------------------------------------------------------------------

func _pick_weather(first := false) -> void:
	var span: Dictionary = WEATHER_SPANS[weather]
	_weather_left = randf_range(float(span["min"]), float(span["max"]))
	if first:
		return
	var total := 0
	for w in WEATHER_WEIGHTS:
		total += int(WEATHER_WEIGHTS[w])
	var roll := randi() % total
	for w in WEATHER_WEIGHTS:
		roll -= int(WEATHER_WEIGHTS[w])
		if roll < 0:
			weather = w
			var next_span: Dictionary = WEATHER_SPANS[w]
			_weather_left = randf_range(float(next_span["min"]),
				float(next_span["max"]))
			return

func _advance_weather() -> void:
	_pick_weather()

## Seconds remaining on the current weather state — read by
## MultiplayerManager for client sync.
func weather_time_left() -> float:
	return _weather_left

## Debug/chat: set the clock directly — /time set <hour> or a named
## phase. Wraps into 0..24.
func set_time_hours(new_hours: float) -> void:
	time_hours = fmod(new_hours, 24.0)

## Debug/chat: force a weather state immediately (sets a fresh
## duration span like the state machine would).
func set_weather(new_weather: int) -> void:
	weather = clampi(new_weather, 0, WEATHER_ORDER.size() - 1)
	var span: Dictionary = WEATHER_SPANS[weather]
	_weather_left = randf_range(float(span["min"]), float(span["max"]))

## Debug: step to the next weather state immediately.
func cycle_weather() -> void:
	weather = WEATHER_ORDER[(weather + 1) % WEATHER_ORDER.size()]
	var span: Dictionary = WEATHER_SPANS[weather]
	_weather_left = randf_range(float(span["min"]), float(span["max"]))

## Multiplayer client entry point — MultiplayerManager's sync RPC.
func apply_synced_state(new_hours: float, new_weather: int,
		weather_left: float) -> void:
	time_hours = fmod(new_hours, 24.0)
	weather = clampi(new_weather, 0, 3)
	_weather_left = maxf(weather_left, 1.0)

# ------------------------------------------------------------------
# Visuals
# ------------------------------------------------------------------

func _apply_visuals() -> void:
	var grade := WEATHER_GRADE[weather] as Dictionary
	var dim := float(grade["dim"])
	var desat := float(grade["desat"])
	var top := _desaturate(_grade_at(time_hours, true) * dim, desat)
	var bottom := _desaturate(_grade_at(time_hours, false) * dim, desat)
	# The sky grade lives in each room's deemphasis ShaderMaterial
	# (NeighborDeemphasis shader): outdoor rooms multiply their sprites
	# by it per pixel; cozy/dark rooms blend their mood tint toward it
	# as the grade brightens (daylight reaches interiors); building
	# rooms carry no material at all. Camera uniforms ride along for
	# future per-pixel world effects.
	if _room_world == null or not is_instance_valid(_room_world):
		_room_world = get_tree().get_first_node_in_group(&"room_worlds") \
			as RoomWorld
	if _world_camera == null or not is_instance_valid(_world_camera):
		_world_camera = get_tree().root.find_child("WorldCamera", true, false) \
			as Camera2D
	if _room_world != null and _room_world.visuals != null:
		_room_world.visuals.set_sky_grade(top, bottom,
			float(get_viewport().size.y),
			_world_camera.global_position if _world_camera != null else Vector2.ZERO,
			_world_camera.zoom.x if _world_camera != null else 1.0,
			_sun_level(), _cloud_cover())
	_sync_player_materials()
	if _weather_fx != null:
		_weather_fx.set_weather(float(grade["rain"]), weather == Weather.STORM)

## Players aren't room children, so set_deemphasis can't reach them —
## mirror each avatar's CURRENT room material onto its sprite every
## frame (enemies already get this via CombatManager's sync). Works
## for remote avatars too since they carry their own .room.
func _sync_player_materials() -> void:
	for node in get_tree().get_nodes_in_group(&"player"):
		var p := node as Player
		if p == null or p.visual == null:
			continue
		# Light levels apply to the cell the avatar stands on — a
		# player near a lamp picks up its level material, not just
		# the flat room material.
		var mat: Material = null
		if p.room != null:
			if _room_world != null and _room_world.visuals != null:
				mat = _room_world.visuals.material_for_cell(p.room, p.grid_position)
			else:
				mat = p.room.deemphasis_material
		if p.visual.material != mat:
			p.visual.material = mat

## Sun level 0-12: the daylight ramp — 0 at night, climbs slowly
## through the morning (full ~11h), holds through midday, fades by
## ~8pm. RoomVisuals turns it into per-cell light levels outdoors.
func _sun_level() -> int:
	var h := time_hours
	var day := smoothstep(6.0, 11.0, h) * (1.0 - smoothstep(16.5, 20.0, h))
	return int(round(day * float(RoomVisuals.MAX_LIGHT_LEVEL)))

## Cloud-shadow coverage 0-1: same daylight ramp scaled per weather
## — clear skies get the full drifting pattern, storms already dim
## everything so they need less.
const WEATHER_CLOUD := {
	Weather.CLEAR: 1.0, Weather.CLOUDY: 0.7,
	Weather.RAIN: 0.4, Weather.STORM: 0.2,
}
func _cloud_cover() -> float:
	var h := time_hours
	var day := smoothstep(6.0, 11.0, h) * (1.0 - smoothstep(16.5, 20.0, h))
	return day * float(WEATHER_CLOUD[weather])

## Interpolated grade color at time_hours — top (horizon) or bottom.
func _grade_at(hour: float, is_top: bool) -> Color:
	for i in range(GRADE_KEYS.size() - 1):
		var a: Dictionary = GRADE_KEYS[i]
		var b: Dictionary = GRADE_KEYS[i + 1]
		var h0 := float(a["h"])
		var h1 := float(b["h"])
		if hour >= h0 and hour <= h1:
			var t := 0.0 if h1 <= h0 else (hour - h0) / (h1 - h0)
			var ca: Color = a["top"] if is_top else a["bottom"]
			var cb: Color = b["top"] if is_top else b["bottom"]
			return ca.lerp(cb, t)
	var last: Dictionary = GRADE_KEYS[GRADE_KEYS.size() - 1]
	return last["top"] if is_top else last["bottom"]

func _desaturate(color: Color, amount: float) -> Color:
	if amount <= 0.0:
		return color
	var grey := Color(color.r, color.g, color.b).get_luminance()
	return color.lerp(Color(grey, grey, grey), amount)


