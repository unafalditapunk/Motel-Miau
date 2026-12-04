class_name Inventory
extends Node

## Player-owned item storage: a fixed grid of slots holding item
## stacks. Phase 1 is the data core only — no UI, no persistence
## (a later phase adds the player_state.json block), no equipment
## slots, no loot.
##
## Model:
## - slots is an Array of slot_capacity entries; each entry is null
##   (empty) or a Dictionary {"item_id": StringName, "count": int}.
##   Stackable items (ItemCatalog stack_max > 1) merge up to their
##   cap; non-stackable items always sit one-per-slot at count 1.
## - Item definitions live in ItemCatalog — this class stores only
##   owned quantities, never def data.
## - Every mutating op returns {ok: bool, reason: StringName} plus
##   op-specific extras (added/removed/slot); reason is &"" on
##   success, matching CombatActionResolver's convention. Failed ops
##   leave the inventory untouched.
## - inventory_changed fires after every successful mutation — UI
##   and future systems hook it instead of polling.
##
## Found via Inventory.find(tree) like CharacterProgression.find —
## group "inventories".
##
## Persistence (Phase 2): character-owned data lives in
## character.json at FloorSaveSystem.save_root — a FILE beside the
## floor dirs, so --saves=/save_root redirects isolate it and every
## floor-dir scan (which lists directories only) ignores it. The
## inventory block sits next to "version" so future character
## blocks can share the file. Loaded in _ready, flushed on every
## inventory_changed; floor transitions never touch it — there is
## exactly one Inventory per WorldBootstrap for the whole session.

signal inventory_changed

const SERIAL_VERSION := 1
const CHARACTER_VERSION := 1
const CHARACTER_FILE := "character.json"

## Number of slots. Set before add_child (or via from_dict) — _ready
## sizes the backing array to it.
var slot_capacity := 20

## Slot contents: null or {"item_id": StringName, "count": int}.
## Public read access; mutations go through the ops below so
## inventory_changed stays the single change signal.
var slots: Array = []

## True while unsaved mutations exist — flush() writes only when set,
## so save_game checkpoints and shutdown stay free when clean.
var _dirty := false

func _ready() -> void:
	add_to_group(&"inventories")
	_ensure_slots()
	inventory_changed.connect(_on_inventory_changed)
	load_from_disk()

func _on_inventory_changed() -> void:
	_dirty = true
	flush()

## First inventory node in the tree, or null.
static func find(tree: SceneTree) -> Inventory:
	if tree == null:
		return null
	for node in tree.get_nodes_in_group(&"inventories"):
		var inventory := node as Inventory
		if inventory != null:
			return inventory
	return null

# ------------------------------------------------------------------
# Queries
# ------------------------------------------------------------------

## Slot contents at index (null when empty or out of range).
func slot_at(index: int) -> Variant:
	_ensure_slots()
	if index < 0 or index >= slots.size():
		return null
	return slots[index]

## Total owned count of an item across all stacks.
func count_of(item_id: StringName) -> int:
	var total := 0
	for slot in slots:
		if slot is Dictionary and slot.get("item_id") == item_id:
			total += int(slot.get("count", 0))
	return total

# ------------------------------------------------------------------
# Mutations
# ------------------------------------------------------------------

## Adds up to `count` of item_id: tops up existing partial stacks
## first, then fills empty slots (one new stack per slot, capped at
## stack_max). Partial adds succeed — `added` reports how many fit.
## Returns {ok, reason, added, remaining?}.
func add_item(item_id: StringName, count := 1) -> Dictionary:
	_ensure_slots()
	if count <= 0:
		return _fail(&"invalid_count")
	if not ItemCatalog.has(item_id):
		return _fail(&"unknown_item")
	var stack_max := ItemCatalog.stack_max(item_id)
	var remaining := count
	var added := 0
	if stack_max > 1:
		for slot in slots:
			if remaining <= 0:
				break
			if not (slot is Dictionary) or slot.get("item_id") != item_id:
				continue
			var room := stack_max - int(slot.get("count", 0))
			if room <= 0:
				continue
			var take := mini(room, remaining)
			slot["count"] = int(slot.get("count", 0)) + take
			remaining -= take
			added += take
	for i in slots.size():
		if remaining <= 0:
			break
		if slots[i] != null:
			continue
		if stack_max > 1:
			var put := mini(stack_max, remaining)
			slots[i] = {"item_id": item_id, "count": put}
			remaining -= put
			added += put
		else:
			slots[i] = {"item_id": item_id, "count": 1}
			remaining -= 1
			added += 1
	if added == 0:
		return {"ok": false, "reason": &"no_space", "added": 0}
	var result := {"ok": true, "reason": &"", "added": added}
	if remaining > 0:
		result["reason"] = &"partial"
		result["remaining"] = remaining
	inventory_changed.emit()
	return result

## Removes up to `count` of item_id, consuming stacks front to
## back. Fails with &"insufficient_quantity" when the owned total is
## smaller — the inventory is left untouched.
func remove_item(item_id: StringName, count := 1) -> Dictionary:
	_ensure_slots()
	if count <= 0:
		return _fail(&"invalid_count")
	if not ItemCatalog.has(item_id):
		return _fail(&"unknown_item")
	if count_of(item_id) < count:
		return _fail(&"insufficient_quantity")
	var remaining := count
	for i in slots.size():
		if remaining <= 0:
			break
		var slot: Variant = slots[i]
		if not (slot is Dictionary) or slot.get("item_id") != item_id:
			continue
		var take := mini(int(slot.get("count", 0)), remaining)
		var left := int(slot.get("count", 0)) - take
		if left <= 0:
			slots[i] = null
		else:
			slot["count"] = left
		remaining -= take
	inventory_changed.emit()
	return {"ok": true, "reason": &"", "removed": count}

## Moves the whole stack at from_slot: onto an empty slot it
## relocates, onto a partial stack of the SAME item it merges (up to
## stack_max, leftover stays behind), onto a different item the two
## stacks swap places. from == to is a successful no-op.
func move_stack(from_slot: int, to_slot: int) -> Dictionary:
	_ensure_slots()
	if from_slot < 0 or from_slot >= slots.size() \
			or to_slot < 0 or to_slot >= slots.size():
		return _fail(&"invalid_slot")
	if from_slot == to_slot:
		return {"ok": true, "reason": &""}
	var src: Variant = slots[from_slot]
	if src == null:
		return _fail(&"empty_slot")
	var dst: Variant = slots[to_slot]
	if dst == null:
		slots[to_slot] = src
		slots[from_slot] = null
	elif (dst as Dictionary).get("item_id") == (src as Dictionary).get("item_id"):
		var stack_max := ItemCatalog.stack_max(
			StringName((src as Dictionary).get("item_id")))
		var space := stack_max - int((dst as Dictionary).get("count", 0))
		if space <= 0:
			return _fail(&"stack_full")
		var amount := mini(space, int((src as Dictionary).get("count", 0)))
		(dst as Dictionary)["count"] = int((dst as Dictionary).get("count", 0)) + amount
		var left := int((src as Dictionary).get("count", 0)) - amount
		if left <= 0:
			slots[from_slot] = null
		else:
			(src as Dictionary)["count"] = left
	else:
		slots[from_slot] = dst
		slots[to_slot] = src
	inventory_changed.emit()
	return {"ok": true, "reason": &""}

## Splits `amount` off the stack at slot_index into the first empty
## slot. Requires 1 <= amount < current count — moving a whole stack
## is move_stack's job. Returns the target index in "slot".
func split_stack(slot_index: int, amount: int) -> Dictionary:
	_ensure_slots()
	if slot_index < 0 or slot_index >= slots.size():
		return _fail(&"invalid_slot")
	var src: Variant = slots[slot_index]
	if src == null:
		return _fail(&"empty_slot")
	var count := int((src as Dictionary).get("count", 0))
	if amount < 1 or amount >= count:
		return _fail(&"invalid_amount")
	var target := _first_empty_slot()
	if target < 0:
		return _fail(&"no_space")
	(src as Dictionary)["count"] = count - amount
	slots[target] = {"item_id": (src as Dictionary).get("item_id"),
		"count": amount}
	inventory_changed.emit()
	return {"ok": true, "reason": &"", "slot": target}

## Sort + compact in one pass: stackables merge into the fewest
## possible stacks (counts summed, then re-chunked at stack_max),
## non-stackables stay one-per-slot, and every entry is ordered by
## (category, display_name, item_id) then packed from slot 0 —
## trailing slots end up null. Emits inventory_changed only when
## the arrangement actually changed. Returns {ok, changed}.
func sort_compact() -> Dictionary:
	_ensure_slots()
	var units: Array = []
	var totals := {}
	for slot in slots:
		if not (slot is Dictionary):
			continue
		var item_id := StringName(slot.get("item_id", &""))
		var count := int(slot.get("count", 0))
		if count <= 0 or not ItemCatalog.has(item_id):
			continue
		if ItemCatalog.stack_max(item_id) > 1:
			totals[item_id] = int(totals.get(item_id, 0)) + count
		else:
			for i in count:
				units.append({"item_id": item_id, "count": 1})
	for item_id in totals:
		var remaining := int(totals[item_id])
		var cap := ItemCatalog.stack_max(item_id)
		while remaining > 0:
			var put := mini(cap, remaining)
			units.append({"item_id": item_id, "count": put})
			remaining -= put
	units.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var da := ItemCatalog.def(StringName(a["item_id"]))
		var db := ItemCatalog.def(StringName(b["item_id"]))
		var ka := "%s|%s|%s" % [str(da.get("category", "")),
			str(da.get("display_name", "")), str(a["item_id"])]
		var kb := "%s|%s|%s" % [str(db.get("category", "")),
			str(db.get("display_name", "")), str(b["item_id"])]
		return ka < kb)
	var before := slots.duplicate()
	for i in slots.size():
		slots[i] = null
	# Compaction can never exceed capacity: merging only reduces
	# the slot count, non-stackables keep one slot per unit.
	for i in mini(units.size(), slots.size()):
		slots[i] = units[i]
	var changed := false
	for i in slots.size():
		if slots[i] != before[i]:
			changed = true
			break
	if changed:
		inventory_changed.emit()
	return {"ok": true, "reason": &"", "changed": changed}

# ------------------------------------------------------------------
# Serialization
# ------------------------------------------------------------------

func to_dict() -> Dictionary:
	var out: Array = []
	for slot in slots:
		if slot == null:
			out.append(null)
		else:
			out.append({
				"item_id": String((slot as Dictionary).get("item_id", &"")),
				"count": int((slot as Dictionary).get("count", 0)),
			})
	return {"version": SERIAL_VERSION, "slots": out}

## Rebuilds slots from a to_dict() payload. Unknown item ids are
## dropped (forward compat, same rule as CharacterProgression) and
## counts clamp to the def's stack_max. Does NOT emit
## inventory_changed — load paths call this during setup.
func from_dict(data: Dictionary) -> void:
	_ensure_slots()
	for i in slots.size():
		slots[i] = null
	var raw_slots: Variant = data.get("slots", [])
	if not (raw_slots is Array):
		return
	for i in mini((raw_slots as Array).size(), slots.size()):
		var raw: Variant = (raw_slots as Array)[i]
		if not (raw is Dictionary):
			continue
		var item_id := StringName(str((raw as Dictionary).get("item_id", "")))
		var count := int((raw as Dictionary).get("count", 0))
		if ItemCatalog.has(item_id) and count > 0:
			slots[i] = {"item_id": item_id,
				"count": mini(count, ItemCatalog.stack_max(item_id))}

# ------------------------------------------------------------------
# Persistence (character.json at the floor save root)
# ------------------------------------------------------------------

## character.json path — sits at FloorSaveSystem.save_root beside
## the floor directories, never inside one.
static func character_path() -> String:
	return FloorSaveSystem.save_root.path_join(CHARACTER_FILE)

## Reads the "inventory" block from character.json. Missing files,
## malformed JSON, wrong versions, and absent blocks all leave the
## default empty inventory — load never fails loudly. Returns true
## when a compatible block was applied.
func load_from_disk() -> bool:
	var data := _read_json(character_path())
	var block: Variant = data.get("inventory")
	if int(data.get("version", 0)) != CHARACTER_VERSION \
			or not (block is Dictionary):
		return false
	from_dict(block as Dictionary)
	_dirty = false
	return true

## Writes {"version", "inventory": to_dict()} into character.json,
## read-modify-write so future sibling blocks survive. No-ops while
## _dirty is clear — inventory_changed already flushed the change.
func flush() -> bool:
	if not _dirty:
		return false
	var path := character_path()
	var data := _read_json(path)
	data["version"] = CHARACTER_VERSION
	data["inventory"] = to_dict()
	if not _write_json(path, data):
		return false
	_dirty = false
	return true

func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	return parsed if parsed is Dictionary else {}

func _write_json(path: String, data: Dictionary) -> bool:
	var dir_path := path.get_base_dir()
	if DirAccess.make_dir_recursive_absolute(dir_path) != OK \
			and DirAccess.dir_exists_absolute(dir_path) == false:
		push_warning("Inventory: cannot create '%s'." % dir_path)
		return false
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_warning("Inventory: cannot write '%s'." % path)
		return false
	file.store_string(JSON.stringify(data, "\t"))
	file.close()
	return true

# ------------------------------------------------------------------
# Internals
# ------------------------------------------------------------------

func _ensure_slots() -> void:
	while slots.size() < slot_capacity:
		slots.append(null)
	if slots.size() > slot_capacity:
		slots.resize(slot_capacity)

func _first_empty_slot() -> int:
	for i in slots.size():
		if slots[i] == null:
			return i
	return -1

func _fail(reason: StringName) -> Dictionary:
	return {"ok": false, "reason": reason}
