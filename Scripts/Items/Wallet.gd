class_name Wallet
extends Node

## Player-owned currency balances: a flat {currency_id: int} dict.
## Phase 1 covers display + persistence only — no shops, no loot
## yet. Coins are stored as integer CENTS (302 = "3$ 2¢"); teeth
## are a plain count.
##
## Model:
## - balances keys come from CURRENCIES — unknown ids are rejected
##   by the ops, same convention as ItemCatalog/Inventory.
## - Every mutating op returns {ok, reason, ...} and emits
##   wallet_changed only on success.
## - Persistence: the "wallet" block of character.json at
##   FloorSaveSystem.save_root — the same file Inventory uses;
##   both sides read-modify-write so sibling blocks survive.
##
## Found via Wallet.find(tree) like Inventory.find — group
## "wallets". Exactly one per WorldBootstrap for the session.

signal wallet_changed

const CHARACTER_VERSION := 1
const CHARACTER_FILE := "character.json"

## Currency display metadata, in list order. "coins" balances are
## cents; the panel splits them into $/¢ for display.
const CURRENCIES := [
	{"id": &"coins", "label": "Coins",
		"color": Color(1.0, 0.82, 0.25)},
	{"id": &"teeth", "label": "Teeth",
		"color": Color(0.95, 0.95, 0.95)},
]

## Owned amounts per currency id (missing key = 0).
var balances := {}

## True while unsaved mutations exist — flush() writes only when
## set, so save_game checkpoints stay free when clean.
var _dirty := false

func _ready() -> void:
	add_to_group(&"wallets")
	wallet_changed.connect(_on_wallet_changed)
	load_from_disk()

func _on_wallet_changed() -> void:
	_dirty = true
	flush()

## First wallet node in the tree, or null.
static func find(tree: SceneTree) -> Wallet:
	if tree == null:
		return null
	for node in tree.get_nodes_in_group(&"wallets"):
		var wallet := node as Wallet
		if wallet != null:
			return wallet
	return null

static func has_currency(currency_id: StringName) -> bool:
	for entry in CURRENCIES:
		if entry["id"] == currency_id:
			return true
	return false

static func label_of(currency_id: StringName) -> String:
	for entry in CURRENCIES:
		if entry["id"] == currency_id:
			return str(entry["label"])
	return "?"

static func color_of(currency_id: StringName) -> Color:
	for entry in CURRENCIES:
		if entry["id"] == currency_id:
			return entry["color"]
	return Color.WHITE

# ------------------------------------------------------------------
# Queries / mutations
# ------------------------------------------------------------------

## Owned amount of a currency (0 for unknown/missing).
func balance(currency_id: StringName) -> int:
	return int(balances.get(currency_id, 0))

## Adds `amount` of a currency. Fails on unknown id or amount <= 0.
func add(currency_id: StringName, amount: int) -> Dictionary:
	if amount <= 0:
		return _fail(&"invalid_amount")
	if not has_currency(currency_id):
		return _fail(&"unknown_currency")
	balances[currency_id] = balance(currency_id) + amount
	wallet_changed.emit()
	return {"ok": true, "reason": &"", "added": amount}

## Removes up to `amount` — fails with &"insufficient_funds" when
## the balance is smaller, leaving balances untouched.
func remove(currency_id: StringName, amount: int) -> Dictionary:
	if amount <= 0:
		return _fail(&"invalid_amount")
	if not has_currency(currency_id):
		return _fail(&"unknown_currency")
	if balance(currency_id) < amount:
		return _fail(&"insufficient_funds")
	balances[currency_id] = balance(currency_id) - amount
	wallet_changed.emit()
	return {"ok": true, "reason": &"", "removed": amount}

# ------------------------------------------------------------------
# Serialization
# ------------------------------------------------------------------

func to_dict() -> Dictionary:
	var out := {}
	for entry in CURRENCIES:
		var id: StringName = entry["id"]
		out[String(id)] = balance(id)
	return out

## Rebuilds balances from a to_dict() payload. Unknown keys are
## dropped; missing currencies read as 0. Does NOT emit
## wallet_changed — load paths call this during setup.
func from_dict(data: Dictionary) -> void:
	balances.clear()
	for entry in CURRENCIES:
		var id: StringName = entry["id"]
		var value := int(data.get(String(id), 0))
		if value > 0:
			balances[id] = value

# ------------------------------------------------------------------
# Persistence (character.json at the floor save root)
# ------------------------------------------------------------------

## character.json path — same file Inventory uses.
static func character_path() -> String:
	return FloorSaveSystem.save_root.path_join(CHARACTER_FILE)

## Reads the "wallet" block from character.json. Missing files,
## malformed JSON, and absent blocks all leave zero balances.
func load_from_disk() -> bool:
	var data := _read_json(character_path())
	var block: Variant = data.get("wallet")
	if int(data.get("version", 0)) != CHARACTER_VERSION \
			or not (block is Dictionary):
		return false
	from_dict(block as Dictionary)
	_dirty = false
	return true

## Writes {"version", "wallet": to_dict()} into character.json,
## read-modify-write so the inventory block survives. No-ops while
## _dirty is clear — wallet_changed already flushed the change.
func flush() -> bool:
	if not _dirty:
		return false
	var path := character_path()
	var data := _read_json(path)
	data["version"] = CHARACTER_VERSION
	data["wallet"] = to_dict()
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
		push_warning("Wallet: cannot create '%s'." % dir_path)
		return false
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_warning("Wallet: cannot write '%s'." % path)
		return false
	file.store_string(JSON.stringify(data, "\t"))
	file.close()
	return true

func _fail(reason: StringName) -> Dictionary:
	return {"ok": false, "reason": reason}
