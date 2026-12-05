extends SceneTree

## DayNightCycle smoke test: phase mapping, gameplay scales, grade
## interpolation, weather FX wiring, and the client sync entry point.
## Self-contained — no WorldBootstrap; the cycle is instantiated bare
## so nothing else can drift the assertions. (_apply_visuals pushes
## the grade into room materials — covered by RoomLightingSmokeTest.)

var _failures: Array[String] = []
var _frames := 0
var _cycle: DayNightCycle

func _initialize() -> void:
	_cycle = DayNightCycle.new()
	# Huge cycle_seconds freezes the clock — tests set time_hours
	# directly instead of waiting for the sim to advance.
	_cycle.cycle_seconds = 1.0e9
	root.add_child(_cycle)

func _process(_delta: float) -> bool:
	_frames += 1
	if _frames < 5:
		return false
	_run_checks()
	_report()
	quit()
	return true

func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)

func _run_checks() -> void:
	_expect(_cycle.is_in_group(DayNightCycle.GROUP),
		"cycle did not join its group")
	_expect(_cycle.get_node_or_null("WeatherFX") is WeatherFX,
		"cycle has no WeatherFX child")
	# Phase mapping across the 24h clock.
	for pair in [[12.0, &"day"], [23.0, &"night"], [2.0, &"night"],
			[6.0, &"dawn"], [19.0, &"dusk"]]:
		_cycle.time_hours = pair[0]
		_expect(_cycle.phase() == pair[1],
			"phase at %sh should be %s, got %s" % [
				pair[0], pair[1], _cycle.phase()])
	# Gameplay scales: neutral-ish day, hostile night, storm on top.
	_cycle.time_hours = 12.0
	_cycle.weather = DayNightCycle.Weather.CLEAR
	_cycle.gameplay_effects = true
	var day_spawn := _cycle.spawn_interval_scale()
	_expect(day_spawn > 1.2 and day_spawn < 1.5,
		"day spawn scale should be ~1.35, got %s" % day_spawn)
	_cycle.time_hours = 23.0
	_cycle.weather = DayNightCycle.Weather.CLEAR
	_expect(is_equal_approx(_cycle.spawn_interval_scale(), 0.5),
		"night spawn scale should be 0.5")
	_expect(is_equal_approx(_cycle.enemy_hp_scale(), 1.25),
		"night HP scale should be 1.25")
	_expect(is_equal_approx(_cycle.enemy_damage_scale(), 1.25),
		"night damage scale should be 1.25")
	_cycle.weather = DayNightCycle.Weather.STORM
	_expect(_cycle.enemy_damage_scale() > 1.8,
		"night+storm damage should stack past 1.8")
	_expect(_cycle.enemy_hp_scale() >= 1.4,
		"storm HP scale should be >= 1.4")
	_cycle.gameplay_effects = false
	_expect(is_equal_approx(_cycle.spawn_interval_scale(), 1.0)
		and is_equal_approx(_cycle.enemy_damage_scale(), 1.0),
		"gameplay_effects=false should neutralize all scales")
	_cycle.gameplay_effects = true
	# Grade interpolation: midday is the bright keyframe, midnight dark.
	var day_top := _cycle._grade_at(12.0, true)
	var night_top := _cycle._grade_at(0.0, true)
	_expect(day_top.get_luminance() > night_top.get_luminance() + 0.3,
		"day grade should be much brighter than night")
	# _apply_visuals runs clean with no world/camera present.
	_cycle.time_hours = 0.0
	_cycle.weather = DayNightCycle.Weather.CLEAR
	_cycle._apply_visuals()
	# Sync entry point: client-side state application.
	_cycle.apply_synced_state(18.5, DayNightCycle.Weather.RAIN, 42.0)
	_expect(is_equal_approx(_cycle.time_hours, 18.5),
		"apply_synced_state should set time_hours")
	_expect(_cycle.weather == DayNightCycle.Weather.RAIN,
		"apply_synced_state should set weather")
	_expect(is_equal_approx(_cycle.weather_time_left(), 42.0),
		"apply_synced_state should set weather_time_left")
	# Weather debug cycle advances the enum.
	_cycle.cycle_weather()
	_expect(_cycle.weather == DayNightCycle.Weather.STORM,
		"cycle_weather should advance RAIN -> STORM")

func _report() -> void:
	if _failures.is_empty():
		print("DAY_NIGHT_CYCLE_SMOKE: OK")
	else:
		for failure in _failures:
			print("DAY_NIGHT_CYCLE_SMOKE: FAIL: " + failure)
		print("DAY_NIGHT_CYCLE_SMOKE: FAILED")
