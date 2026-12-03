extends SceneTree

## Smoke test for inventory Phase-2 persistence: character.json at
## FloorSaveSystem.save_root holds {"version", "inventory":
## to_dict()} — loaded on _ready, flushed on inventory_changed,
## independent of floor dirs. All saves redirect to a scratch root;
## each "session" is simulated by adding a fresh Inventory node,
## which loads the file in _ready exactly like a new WorldBootstrap.

const MAT := &"test_material"    # stack_max 10
const RELIC := &"test_relic"      # stack_max 1
const HERB := &"test_herb"        # stack_max 30
const SCRATCH_ROOT := "user://smoke_inventory_persist"
const CAPACITY := 8

var _frames := 0
var _failures: Array[String] = []
var _spawned: Array[Inventory] = []

func _initialize() -> void:
	FloorSaveSystem.save_root = SCRATCH_ROOT
	_remove_dir_contents(SCRATCH_ROOT)

func _setup() -> void:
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
	for inv in _spawned:
		if is_instance_valid(inv):
			inv.queue_free()
	_report()
	quit()
	return true

func _report() -> void:
	if _failures.is_empty():
		print("INVENTORY_PERSISTENCE_SMOKE: OK")
	else:
		print("INVENTORY_PERSISTENCE_SMOKE: FAILED (%d)" % _failures.size())
		for failure in _failures:
			print("  FAIL: %s" % failure)

func _remove_dir_contents(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for file_name in dir.get_files():
		dir.remove(file_name)
	for sub in dir.get_directories():
		_remove_dir_contents(path.path_join(sub))
		DirAccess.remove_absolute(path.path_join(sub))

## Adds an Inventory the way WorldBootstrap._build_inventory does:
## _ready loads character.json and arms the change->flush hook.
func _new_inventory() -> Inventory:
	var inv := Inventory.new()
	inv.name = "Inventory"
	inv.slot_capacity = CAPACITY
	root.add_child(inv)
	_spawned.append(inv)
	return inv

func _write_character(data: Dictionary) -> void:
	var path := Inventory.character_path()
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()

func _slot_layout(inv: Inventory) -> String:
	var out: Array = []
	for slot in inv.slots:
		out.append(slot)
	return str(out)

func _run_checks() -> void:
	# character.json must sit at the save ROOT, never inside a
	# floor dir — that is what makes floor transitions unable to
	# touch it and --saves=/save_root redirects isolate it.
	_expect(Inventory.character_path() == SCRATCH_ROOT.path_join("character.json"),
		"character path should be save_root/character.json, got %s"
		% Inventory.character_path())

	# --- 1+7. Missing file -> empty inventory, no errors ---
	var inv1 := _new_inventory()
	_expect(inv1.load_from_disk() == false,
		"missing character.json should report no data loaded")
	var empty := true
	for slot in inv1.slots:
		if slot != null:
			empty = false
	_expect(empty and inv1.count_of(MAT) == 0,
		"fresh character should start with an empty inventory")

	# --- 2. Mutations persist eagerly via inventory_changed ---
	var changes := [0]
	inv1.inventory_changed.connect(func(): changes[0] += 1)
	inv1.add_item(MAT, 7)
	inv1.add_item(RELIC, 2)
	inv1.add_item(HERB, 3)
	_expect(changes[0] == 3, "each add should emit inventory_changed")
	_expect(FileAccess.file_exists(Inventory.character_path()),
		"character.json should exist after mutations")
	var on_disk := _read_char()
	_expect(int(on_disk.get("version", 0)) == Inventory.CHARACTER_VERSION,
		"character.json should carry the character version")
	_expect(on_disk.get("inventory") is Dictionary,
		"character.json should hold an inventory block")

	# --- 3+4+5+6. Reload restores ids, stack counts, non-stackables,
	# and the exact slot layout (empty slots included). ---
	var inv2 := _new_inventory()
	_expect(inv2.load_from_disk(), "second session should load the file")
	_expect(inv2.count_of(MAT) == 7 and inv2.count_of(RELIC) == 2 \
		and inv2.count_of(HERB) == 3,
		"reload counts wrong: mat=%d relic=%d herb=%d" % [
			inv2.count_of(MAT), inv2.count_of(RELIC), inv2.count_of(HERB)])
	_expect(_slot_layout(inv2) == _slot_layout(inv1),
		"reload should reproduce the exact slot layout")
	# Stack internals: MAT stack holds 7 in one slot, relics are
	# count-1 entries in their own slots.
	var mat_slot := -1
	for i in inv2.slots.size():
		var s: Variant = inv2.slots[i]
		if s is Dictionary and s.get("item_id") == MAT:
			mat_slot = i
			_expect(int(s.get("count", 0)) == 7,
				"stack quantity should survive the round trip")
	_expect(mat_slot >= 0, "material stack missing after reload")
	var relic_count := 0
	for i in inv2.slots.size():
		var s: Variant = inv2.slots[i]
		if s is Dictionary and s.get("item_id") == RELIC:
			relic_count += 1
			_expect(int(s.get("count", 0)) == 1,
				"non-stackable entries must stay count 1")
	_expect(relic_count == 2, "non-stackable items should survive reload")

	# --- 10. Floor transitions can't touch it: churn floor dirs
	# under save_root and confirm the next session loads identically. ---
	var floor_dir := SCRATCH_ROOT.path_join("floor_a")
	DirAccess.make_dir_recursive_absolute(floor_dir)
	var junk := FileAccess.open(floor_dir.path_join("player_state.json"), FileAccess.WRITE)
	junk.store_string("{\"room_coordinates\":[0,0]}")
	junk.close()
	DirAccess.remove_absolute(floor_dir.path_join("player_state.json"))
	DirAccess.remove_absolute(floor_dir)
	var inv3 := _new_inventory()
	_expect(inv3.count_of(MAT) == 7 and inv3.count_of(RELIC) == 2 \
		and inv3.count_of(HERB) == 3,
		"floor-dir churn must not affect inventory contents")

	# --- 8. Malformed character.json -> empty, no crash ---
	var bad := FileAccess.open(Inventory.character_path(), FileAccess.WRITE)
	bad.store_string("{not json!!!")
	bad.close()
	var inv4 := _new_inventory()
	var survived := true
	for slot in inv4.slots:
		if slot != null:
			survived = false
	_expect(survived, "malformed character.json should yield an empty inventory")

	# --- 9. Unknown item ids are dropped by from_dict sanitizing. ---
	_write_character({"version": Inventory.CHARACTER_VERSION, "inventory": {
		"version": Inventory.SERIAL_VERSION, "slots": [
			{"item_id": "bogus_item", "count": 5},
			{"item_id": "test_material", "count": 4},
			{"item_id": "test_relic", "count": 99},
			null, null, null, null, null]}})
	var inv5 := _new_inventory()
	var saw_bogus := false
	var saw_mat := false
	var saw_relic := false
	for slot in inv5.slots:
		if slot is Dictionary:
			if slot.get("item_id") == &"bogus_item":
				saw_bogus = true
			if slot.get("item_id") == MAT and int(slot.get("count", 0)) == 4:
				saw_mat = true
			if slot.get("item_id") == RELIC and int(slot.get("count", 0)) == 1:
				saw_relic = true
	_expect(not saw_bogus, "unknown item id must be dropped on load")
	_expect(saw_mat, "valid stackable entry should load")
	_expect(saw_relic, "oversized non-stackable count should clamp to 1")

	# --- 11. Re-initialization doesn't duplicate: a second World-
	# bootstrap-style Inventory loads the SAME file independently;
	# find() keeps returning the first one in the tree. ---
	var inv6 := _new_inventory()
	var inv7 := _new_inventory()
	_expect(Inventory.find(self) == inv1,
		"Inventory.find should return the first inventory in the tree")
	_expect(inv6.count_of(MAT) == inv7.count_of(MAT) \
		and inv6.count_of(MAT) == 4,
		"re-initialized inventories should load identical contents")

func _read_char() -> Dictionary:
	var path := Inventory.character_path()
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	return parsed if parsed is Dictionary else {}
