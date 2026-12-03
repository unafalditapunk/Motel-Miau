extends SceneTree

## Smoke test for the Phase-1 inventory data core (ItemCatalog +
## Inventory): slot model, stack merging/overflow, non-stackables,
## capacity edge cases, move/split semantics, failure atomicity, and
## to_dict/from_dict round-trips. No UI, no persistence, no world
## fixtures — Inventory is a bare Node.

const MAT := &"test_material"    # stack_max 10
const RELIC := &"test_relic"      # stack_max 1 (non-stackable)
const HERB := &"test_herb"        # stack_max 30
const SCRATCH_ROOT := "user://smoke_inventory"

var _inventory: Inventory
var _frames := 0
var _failures: Array[String] = []
var _changes := 0

func _initialize() -> void:
	# Inventory._ready loads/flushes character.json at save_root —
	# redirect to a scratch dir so the test never touches real saves.
	FloorSaveSystem.save_root = SCRATCH_ROOT
	_remove_dir_contents(SCRATCH_ROOT)

func _setup() -> void:
	_inventory = Inventory.new()
	_inventory.name = "Inventory"
	_inventory.slot_capacity = 6  # small capacity exercises overflow fast
	root.add_child(_inventory)
	_inventory.inventory_changed.connect(func(): _changes += 1)
	_run_checks()

func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)

func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 1:
		_setup()
	if _frames < 3:
		return false
	_report()
	quit()
	return true

func _remove_dir_contents(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for file_name in dir.get_files():
		dir.remove(file_name)
	for sub in dir.get_directories():
		_remove_dir_contents(path.path_join(sub))
		DirAccess.remove_absolute(path.path_join(sub))

func _report() -> void:
	if _failures.is_empty():
		print("INVENTORY_SMOKE: OK")
	else:
		print("INVENTORY_SMOKE: FAILED (%d)" % _failures.size())
		for failure in _failures:
			print("  FAIL: %s" % failure)

## Deep slot snapshot for failure-atomicity comparisons.
func _snapshot() -> Array:
	return _inventory.slots.duplicate(true)

func _same_slots(a: Array, b: Array) -> bool:
	return str(a) == str(b)

func _slot_item(index: int) -> StringName:
	var slot: Variant = _inventory.slots[index]
	return slot.get("item_id") if slot is Dictionary else &""

func _slot_count(index: int) -> int:
	var slot: Variant = _inventory.slots[index]
	return int(slot.get("count", 0)) if slot is Dictionary else 0

func _run_checks() -> void:
	_expect(_inventory != null, "inventory node missing")
	if _inventory == null:
		return

	# --- Catalog ---
	_expect(ItemCatalog.has(MAT) and ItemCatalog.has(RELIC) \
		and ItemCatalog.has(HERB), "test item ids missing from catalog")
	_expect(not ItemCatalog.has(&"nope"), "catalog has() must reject unknown ids")
	_expect(ItemCatalog.stack_max(MAT) == 10 \
		and ItemCatalog.stack_max(RELIC) == 1 \
		and ItemCatalog.stack_max(HERB) == 30,
		"stack_max accessors wrong")

	# --- Initial state ---
	_expect(_inventory.slots.size() == 6, "capacity should size slots to 6")
	var all_empty := true
	for slot in _inventory.slots:
		if slot != null:
			all_empty = false
	_expect(all_empty, "fresh inventory must start empty")
	_expect(_inventory.count_of(MAT) == 0, "count_of on empty must be 0")

	# --- Add stackable: single stack, merge up to stack_max ---
	var r = _inventory.add_item(MAT, 4)
	_expect(bool(r.get("ok", false)) and int(r.get("added", 0)) == 4,
		"add 4 material should succeed, got %s" % str(r))
	_expect(_slot_item(0) == MAT and _slot_count(0) == 4,
		"first stack should hold 4 material")
	var changes_before := _changes
	_inventory.add_item(MAT, 3)
	_expect(_slot_count(0) == 7, "add should merge into the existing stack")
	_expect(_changes > changes_before, "inventory_changed must fire on add")

	# --- Stack limit overflow into additional slots ---
	_inventory.add_item(MAT, 8)  # 7 + 8 = 15 -> stack0 10, stack1 5
	_expect(_slot_count(0) == 10, "first stack should cap at stack_max 10")
	_expect(_slot_item(1) == MAT and _slot_count(1) == 5,
		"overflow should spill into a second stack")
	_expect(_inventory.count_of(MAT) == 15, "count_of should total stacks")

	# --- Top-up prefers existing partial stacks before new slots ---
	_inventory.add_item(MAT, 5)  # fills stack1 to 10, no new slot
	_expect(_inventory.slots[2] == null,
		"top-up should fill partial stacks before opening new slots")
	_expect(_inventory.count_of(MAT) == 20, "count should be 20")

	# --- Non-stackable occupies individual slots ---
	for i in 4:
		_inventory.add_item(RELIC, 1)
	var relic_slots := 0
	for i in _inventory.slots.size():
		if _slot_item(i) == RELIC:
			relic_slots += 1
			_expect(_slot_count(i) == 1,
				"non-stackable entries must always have count 1")
	_expect(relic_slots == 4, "four relics should occupy four slots")
	_expect(_inventory.count_of(RELIC) == 4, "relic count wrong")

	# Slots now: [MAT10, MAT10, RELIC, RELIC, RELIC, RELIC] — full.
	var herb_r = _inventory.add_item(HERB, 3)
	_expect(not bool(herb_r.get("ok", true)) \
		and herb_r.get("reason") == &"no_space" \
		and int(herb_r.get("added", -1)) == 0,
		"full inventory add should fail no_space, got %s" % str(herb_r))

	# --- Partial add when capacity runs out ---
	# Free slot2 (first relic, front-to-back), then a 35-herb request
	# fits only one capped stack of 30.
	_inventory.remove_item(RELIC, 1)
	var partial = _inventory.add_item(HERB, 35)
	_expect(bool(partial.get("ok", false)) \
		and partial.get("reason") == &"partial" \
		and int(partial.get("added", 0)) == 30 \
		and int(partial.get("remaining", 0)) == 5,
		"one free slot should take a capped partial stack, got %s" % str(partial))
	_expect(_slot_item(2) == HERB and _slot_count(2) == 30,
		"herb stack should sit in the freed slot")
	_expect(_inventory.count_of(HERB) == 30, "herb count wrong")

	# --- Non-stackable partial fill, then full refusal ---
	# Slots: [MAT10, MAT10, HERB30, RELIC, RELIC, RELIC] — full again.
	_inventory.remove_item(HERB, 30)  # slot2 empty; 5 slots used
	var nr = _inventory.add_item(RELIC, 2)  # one slot fits, one doesn't
	_expect(bool(nr.get("ok", false)) and int(nr.get("added", 0)) == 1 \
		and nr.get("reason") == &"partial",
		"non-stackable partial add should fit one, got %s" % str(nr))
	_expect(_slot_item(2) == RELIC and _slot_count(2) == 1,
		"the single fitting relic should occupy slot2")
	var nr2 = _inventory.add_item(RELIC, 1)
	_expect(not bool(nr2.get("ok", true)) and nr2.get("reason") == &"no_space",
		"full inventory should refuse non-stackable adds")

	# --- Invalid ops leave state untouched ---
	var snap := _snapshot()
	var bad_id = _inventory.add_item(&"bogus", 1)
	_expect(not bool(bad_id.get("ok", true)) \
		and bad_id.get("reason") == &"unknown_item",
		"unknown item add should fail")
	_expect(not bool(_inventory.add_item(MAT, 0).get("ok", true)),
		"zero-count add should fail")
	_expect(not bool(_inventory.remove_item(&"bogus", 1).get("ok", true)),
		"unknown item remove should fail")
	var over = _inventory.remove_item(MAT, 999)
	_expect(not bool(over.get("ok", true)) \
		and over.get("reason") == &"insufficient_quantity",
		"over-remove should fail insufficient_quantity")
	_expect(_same_slots(_snapshot(), snap),
		"failed ops must not modify the inventory")

	# --- Removing items (drains front stack first) ---
	var rm = _inventory.remove_item(MAT, 12)  # 20 -> 8
	_expect(bool(rm.get("ok", false)) and int(rm.get("removed", 0)) == 12,
		"remove 12 material should succeed")
	_expect(_inventory.count_of(MAT) == 8, "material count after remove wrong")
	_expect(_inventory.slots[0] == null and _slot_item(1) == MAT \
		and _slot_count(1) == 8,
		"remove should drain the front stack then partial the next")

	# --- move_stack ---
	# State: [_, MAT8, RELIC, RELIC, RELIC, RELIC]
	var mv_empty = _inventory.move_stack(1, 0)
	_expect(bool(mv_empty.get("ok", false)), "move to empty slot should work")
	_expect(_inventory.slots[1] == null and _slot_item(0) == MAT \
		and _slot_count(0) == 8, "move should relocate the whole stack")
	# Top-up + spill: +4 MAT -> slot0 caps at 10, remainder opens slot1.
	_inventory.add_item(MAT, 4)
	_expect(_slot_count(0) == 10 and _slot_item(1) == MAT \
		and _slot_count(1) == 2,
		"add should top up then open a new stack")
	# Merge onto a full same-item stack fails without touching state.
	var snap_mv := _snapshot()
	var mv_merge = _inventory.move_stack(1, 0)
	_expect(not bool(mv_merge.get("ok", true)) \
		and mv_merge.get("reason") == &"stack_full",
		"merge onto a full stack should fail stack_full")
	_expect(_same_slots(_snapshot(), snap_mv),
		"failed merge must keep both stacks")
	# Swap different items: slot0 MAT <-> slot5 RELIC.
	var mv_swap = _inventory.move_stack(0, 5)
	_expect(bool(mv_swap.get("ok", false)), "swap move should succeed")
	_expect(_slot_item(0) == RELIC and _slot_item(5) == MAT,
		"swap should exchange the stacks")
	# Same-slot move is a successful no-op.
	_expect(bool(_inventory.move_stack(0, 0).get("ok", false)),
		"same-slot move should be a no-op success")
	# Free slot0 for the empty_slot check, then invalid moves.
	_inventory.remove_item(RELIC, 1)  # slot0 relic -> null
	var snap2 := _snapshot()
	_expect(not bool(_inventory.move_stack(0, 3).get("ok", true)) \
		and _inventory.move_stack(0, 3).get("reason") == &"empty_slot",
		"move from empty slot should fail empty_slot")
	_expect(not bool(_inventory.move_stack(-1, 0).get("ok", true)) \
		and _inventory.move_stack(-1, 0).get("reason") == &"invalid_slot",
		"negative slot should fail invalid_slot")
	_expect(not bool(_inventory.move_stack(0, 99).get("ok", true)) \
		and _inventory.move_stack(0, 99).get("reason") == &"invalid_slot",
		"out-of-range slot should fail invalid_slot")
	_expect(_same_slots(_snapshot(), snap2),
		"failed moves must not modify the inventory")

	# --- split_stack ---
	# State: [_, MAT2, RELIC, RELIC, RELIC, MAT10] — slot5's MAT10
	# splits 4 into the first empty slot (slot0).
	var sp = _inventory.split_stack(5, 4)
	_expect(bool(sp.get("ok", false)) and int(sp.get("slot", -1)) == 0,
		"split should succeed into the first empty slot, got %s" % str(sp))
	_expect(_slot_item(0) == MAT and _slot_count(0) == 4 \
		and _slot_item(5) == MAT and _slot_count(5) == 6,
		"split should divide the stack across two slots")
	# Invalid splits leave state untouched.
	var snap3 := _snapshot()
	_expect(not bool(_inventory.split_stack(0, 0).get("ok", true)) \
		and _inventory.split_stack(0, 0).get("reason") == &"invalid_amount",
		"zero-amount split should fail invalid_amount")
	_expect(not bool(_inventory.split_stack(0, 4).get("ok", true)) \
		and _inventory.split_stack(0, 4).get("reason") == &"invalid_amount",
		"split >= count should fail invalid_amount")
	_expect(not bool(_inventory.split_stack(99, 1).get("ok", true)) \
		and _inventory.split_stack(99, 1).get("reason") == &"invalid_slot",
		"out-of-range split should fail invalid_slot")
	# Every slot is full — a valid split has nowhere to go.
	_expect(not bool(_inventory.split_stack(5, 1).get("ok", true)) \
		and _inventory.split_stack(5, 1).get("reason") == &"no_space",
		"split with no empty slot should fail no_space")
	_expect(_same_slots(_snapshot(), snap3),
		"failed splits must not modify the inventory")

	# --- Serialization round-trip ---
	var data = _inventory.to_dict()
	_expect(int(data.get("version", 0)) == Inventory.SERIAL_VERSION,
		"to_dict should carry the serial version")
	var fresh = Inventory.new()
	fresh.slot_capacity = 6
	root.add_child(fresh)
	fresh.from_dict(data)
	_expect(_same_slots(fresh.slots, _inventory.slots),
		"from_dict should reproduce the slot layout")
	_expect(fresh.count_of(MAT) == _inventory.count_of(MAT) \
		and fresh.count_of(RELIC) == _inventory.count_of(RELIC) \
		and fresh.count_of(HERB) == _inventory.count_of(HERB),
		"from_dict counts should match")
	# Corrupt payloads sanitize: unknown ids dropped, counts clamped.
	var dirty = Inventory.new()
	dirty.slot_capacity = 6
	root.add_child(dirty)
	dirty.from_dict({"version": 1, "slots": [
		{"item_id": "bogus", "count": 5},
		{"item_id": "test_material", "count": 999},
		{"item_id": "test_relic", "count": 1},
		"garbage",
		null, null]})
	_expect(dirty.slots[0] == null, "unknown item id must be dropped")
	_expect(_slot_item_at(dirty, 1) == MAT and _slot_count_at(dirty, 1) == 10,
		"oversized count must clamp to stack_max")
	_expect(_slot_item_at(dirty, 2) == RELIC,
		"valid entry should survive sanitize")
	fresh.queue_free()
	dirty.queue_free()

	# --- inventory_changed fires on success, not on failure ---
	var changes_now := _changes
	_inventory.move_stack(-1, 0)
	_expect(_changes == changes_now, "failed op must not emit inventory_changed")
	_inventory.remove_item(MAT, 1)
	_inventory.add_item(MAT, 1)
	_expect(_changes > changes_now, "successful ops must emit inventory_changed")

func _slot_item_at(inv: Inventory, index: int) -> StringName:
	var slot: Variant = inv.slots[index]
	return slot.get("item_id") if slot is Dictionary else &""

func _slot_count_at(inv: Inventory, index: int) -> int:
	var slot: Variant = inv.slots[index]
	return int(slot.get("count", 0)) if slot is Dictionary else 0
