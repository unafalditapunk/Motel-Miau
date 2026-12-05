class_name LootRoller
extends RefCounted

## Pure EnemyCatalog loot-table roller. One call per kill: rolls every
## table entry independently and merges the awarded counts into a
## single {item_id: count} dict. Stateless and tree-free so it can be
## unit-tested without a CombatManager.

static func roll(enemy_id: StringName) -> Dictionary:
	if enemy_id == &"":
		return {}
	var rolled := {}
	for entry in EnemyCatalog.loot_table(enemy_id):
		if randf() >= float(entry.get("chance", 0.0)):
			continue
		var lo := int(entry.get("min", 1))
		var hi := int(entry.get("max", lo))
		var n := randi_range(mini(lo, hi), maxi(lo, hi))
		if n <= 0:
			continue
		# "item" may be a single id or a list — a list picks one id
		# at random ("any tooth" style drops).
		var item_ref: Variant = entry.get("item", &"")
		var item_id := StringName(&"")
		if item_ref is Array:
			var pool := item_ref as Array
			if pool.is_empty():
				continue
			item_id = StringName(pool[randi() % pool.size()])
		else:
			item_id = StringName(item_ref)
		if item_id == &"":
			continue
		rolled[item_id] = int(rolled.get(item_id, 0)) + n
	return rolled
