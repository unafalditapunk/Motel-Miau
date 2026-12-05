extends SceneTree
## Pure LootRoller smoke test — no CombatManager, no enemy nodes. Checks
## guards, guaranteed drops, table membership and RNG determinism.

var _failures: Array[String] = []
var _done := false

func _initialize() -> void:
	_test_guards()
	_test_slime_table()
	_test_determinism()

func _process(_delta: float) -> bool:
	if _done:
		return true
	_done = true
	if _failures.is_empty():
		print("LOOT_ROLLER_SMOKE: OK")
		quit()
	else:
		for failure in _failures:
			push_error("LOOT_ROLLER_SMOKE: " + failure)
		quit(1)
	return true

func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)

func _test_guards() -> void:
	_expect(LootRoller.roll(&"").is_empty(), "empty enemy id rolls nothing")
	_expect(LootRoller.roll(&"not_a_real_enemy").is_empty(),
		"unknown enemy id rolls nothing")

func _test_slime_table() -> void:
	# Seed fixed so the probabilistic entries are stable across runs
	# (bronze_coin is chance 1.0, so it must always be present).
	seed(424242)
	var rolled := LootRoller.roll(EnemyCatalog.SLIME)
	_expect(rolled.has(&"bronze_coin"), "slime always drops bronze_coin")
	var coins := int(rolled.get(&"bronze_coin", 0))
	_expect(coins >= 1 and coins <= 2, "bronze_coin count should be 1-2, got %d" % coins)
	var allowed := {}
	for entry in EnemyCatalog.loot_table(EnemyCatalog.SLIME):
		var item_ref: Variant = entry.get("item", &"")
		if item_ref is Array:
			for item in item_ref:
				allowed[StringName(item)] = true
		else:
			allowed[StringName(item_ref)] = true
	for item_id in rolled:
		_expect(allowed.has(item_id), "rolled item '%s' is not in the slime table" % item_id)
		_expect(int(rolled[item_id]) > 0, "rolled counts must be positive")

func _test_determinism() -> void:
	seed(987654)
	var first := LootRoller.roll(EnemyCatalog.SLIME)
	seed(987654)
	var second := LootRoller.roll(EnemyCatalog.SLIME)
	_expect(first == second, "same seed should roll the same loot")
