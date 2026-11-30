extends SceneTree

var _vfx: CombatVfx
var _frames := 0
var _elapsed := 0.0
var _failures: Array[String] = []
var _spawned := 0

func _initialize() -> void:
	_vfx = CombatVfx.new()
	root.add_child(_vfx)

func _process(delta: float) -> bool:
	_frames += 1
	_elapsed += delta
	if _frames == 2:
		_exercise_effects()
		return false
	if _elapsed < 2.0:
		return false
	_check_cleanup()
	_report()
	quit()
	return true

func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)

func _exercise_effects() -> void:
	# Procedural textures must all generate.
	for key in ["slash", "impact", "soft", "splat", "shard"]:
		_expect(CombatVfx._texture(key) != null,
			"procedural texture '%s' failed to generate" % key)
	var origin := Vector2(200, 200)
	var target := Vector2(260, 220)
	var dummy := Node2D.new()
	root.add_child(dummy)
	dummy.position = origin
	_vfx.play_slash(origin, 0.5, Color.RED)
	_vfx.play_impact(target, Color(1, 0.8, 0.4))
	_vfx.play_impact(target, Color(0.6, 0.2, 0.2), true)
	_vfx.play_lunge(dummy, target)
	_vfx.spawn_damage_number(target, 3, Color.WHITE)
	_vfx.spawn_heal_number(origin, 4)
	_vfx.play_time_cost(2.0, dummy)
	_vfx.play_time_cost(-3.0, dummy)
	_vfx.play_death_wisp(target)
	for ability_id in [&"frenzy", &"putrid_phlegm", &"drowsiness",
			&"little_sacrifice"]:
		_vfx.play_ability(ability_id, origin, target, dummy, dummy)
	_spawned = _vfx.get_child_count()
	_expect(_spawned > 10,
		"effects spawned too few nodes (%d)" % _spawned)
	# dummy stays alive: play_lunge's tween still targets it and a
	# freed node would spam tween errors. SceneTree teardown reclaims it.

func _check_cleanup() -> void:
	# Every effect is transient — after ~2s only stragglers (none
	# expected) may remain.
	var remaining := _vfx.get_child_count()
	_expect(remaining <= 1,
		"%d effect nodes still alive after 2s" % remaining)

func _report() -> void:
	if _failures.is_empty():
		print("COMBAT_VFX_SMOKE: OK")
	else:
		for failure in _failures:
			push_error("COMBAT_VFX_SMOKE: " + failure)
		print("COMBAT_VFX_SMOKE: FAIL (%d failures)" % _failures.size())
