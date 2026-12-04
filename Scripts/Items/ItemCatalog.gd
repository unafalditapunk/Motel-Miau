class_name ItemCatalog
extends RefCounted

## Static catalog of item definitions. Data only — no state, no
## nodes. Inventory stacks reference these ids; the player's owned
## quantities live in Inventory, never here.
##
## Item def fields:
##   id            StringName — dict key, stable id used by saves
##   display_name  String     — UI label
##   description   String     — tooltip text
##   category      StringName — free-form grouping for now
##                 (&"material", &"relic", ...); future equipment
##                 and crafting read it
##   icon          String     — texture path for the slot icon
##                 (empty -> PixelUi placeholder swatch)
##   stack_max     int        — max count per slot stack; 1 means
##                 the item is NON-stackable and every unit takes
##                 its own slot
##   properties    Dictionary — free-form future stats (equipment
##                 bonuses, consumable effects, recipe inputs...);
##                 "wallet": {"currency": id, "amount": n} marks
##                 currency-form drops (coins/teeth) — taking one
##                 credits the Wallet instead of a bag slot
##
## The TEST_* entries are placeholders that exist to exercise the
## stack/slot rules — they are NOT final game content.

const ITEMS := {
	&"test_material": {
		"display_name": "Test Material",
		"description": "A stackable test material.",
		"category": &"material",
		"icon": "",
		"stack_max": 10,
		"properties": {},
	},
	&"test_relic": {
		"display_name": "Test Relic",
		"description": "A non-stackable test item.",
		"category": &"relic",
		"icon": "",
		"stack_max": 1,
		"properties": {},
	},
	&"test_herb": {
		"display_name": "Test Herb",
		"description": "Another stackable test material.",
		"category": &"material",
		"icon": "",
		"stack_max": 30,
		"properties": {},
	},
	# --- Real items (Assets/UI/Sprites/items/) ---
	&"bronze_coin": {
		"display_name": "Bronze Coin",
		"description": "A plain bronze coin, warm to the touch. \"Take it to the pouch and it turns into coin.\"",
		"category": &"currency",
		"icon": "res://Assets/UI/Sprites/items/a_bronze_coin.png",
		"stack_max": 99,
		"properties": {"wallet": {"currency": &"coins", "amount": 5}},
	},
	&"silver_coin": {
		"display_name": "Silver Coin",
		"description": "A shiny silver coin that never quite stops tarnishing. Worth more than bronze at the pouch.",
		"category": &"currency",
		"icon": "res://Assets/UI/Sprites/items/a_silver_coin.png",
		"stack_max": 99,
		"properties": {"wallet": {"currency": &"coins", "amount": 25}},
	},
	&"gold_coin": {
		"display_name": "Gold Coin",
		"description": "A valuable gold coin, heavy and gaudy. The pouch counts it as a small fortune.",
		"category": &"currency",
		"icon": "res://Assets/UI/Sprites/items/a_gold_coin.png",
		"stack_max": 99,
		"properties": {"wallet": {"currency": &"coins", "amount": 100}},
	},
	&"bloody_canine_tooth": {
		"display_name": "Bloody Canine Tooth",
		"description": "A canine tooth caked in blood, still faintly warm. The pouch accepts it as a tooth.",
		"category": &"material",
		"icon": "res://Assets/UI/Sprites/items/a_bloody_canine_tooth.png",
		"stack_max": 10,
		"properties": {"wallet": {"currency": &"teeth", "amount": 1}},
	},
	&"bloody_incisor_tooth": {
		"display_name": "Bloody Incisor Tooth",
		"description": "An incisor tooth caked in blood. Sharp, and somehow still hungry.",
		"category": &"material",
		"icon": "res://Assets/UI/Sprites/items/a_bloody_incisor_tooth.png",
		"stack_max": 10,
		"properties": {"wallet": {"currency": &"teeth", "amount": 1}},
	},
	&"bloody_molar_tooth": {
		"display_name": "Bloody Molar Tooth",
		"description": "A molar tooth caked in blood — the kind used for grinding, apparently.",
		"category": &"material",
		"icon": "res://Assets/UI/Sprites/items/a_bloody_molar_tooth.png",
		"stack_max": 10,
		"properties": {"wallet": {"currency": &"teeth", "amount": 1}},
	},
	&"bloody_premolar_tooth": {
		"display_name": "Bloody Premolar Tooth",
		"description": "A premolar tooth caked in blood. Between the canine and the molar, between life and whatever this is.",
		"category": &"material",
		"icon": "res://Assets/UI/Sprites/items/a_bloody_premolar_tooth.png",
		"stack_max": 10,
		"properties": {"wallet": {"currency": &"teeth", "amount": 1}},
	},
	&"glass_of_blue_slime_water": {
		"display_name": "Glass of Blue Slime Water",
		"description": "A glass of glowing blue slime water. It hums faintly when you hold it. Probably fine.",
		"category": &"consumable",
		"icon": "res://Assets/UI/Sprites/items/a_glass_of_blue_slime_water.png",
		"stack_max": 10,
		"properties": {},
	},
	&"cookie_with_cream": {
		"display_name": "Cookie with Cream",
		"description": "A cookie stuffed with cream. Smells like a bakery that shouldn't exist here.",
		"category": &"consumable",
		"icon": "res://Assets/UI/Sprites/items/a_cookie_with_cream.png",
		"stack_max": 10,
		"properties": {},
	},
	&"dirty_ball_of_bog": {
		"display_name": "Dirty Ball of Bog",
		"description": "A grimy clump of bog, still dripping. Something probably lives in it. Probably.",
		"category": &"material",
		"icon": "res://Assets/UI/Sprites/items/a_dirty_ball_of_bog.png",
		"stack_max": 20,
		"properties": {},
	},
}

static func has(item_id: StringName) -> bool:
	return ITEMS.has(item_id)

static func def(item_id: StringName) -> Dictionary:
	return ITEMS.get(item_id, {})

static func ids() -> Array[StringName]:
	var result: Array[StringName] = []
	for key in ITEMS:
		result.append(key)
	return result

static func display_name(item_id: StringName) -> String:
	return str(def(item_id).get("display_name", "Item"))

static func stack_max(item_id: StringName) -> int:
	return maxi(1, int(def(item_id).get("stack_max", 1)))

## Wallet conversion for currency-form items: {"currency", "amount"}
## credited per single item taken, or {} for normal items.
static func wallet_value(item_id: StringName) -> Dictionary:
	var props: Variant = def(item_id).get("properties", {})
	if not (props is Dictionary):
		return {}
	var w: Variant = (props as Dictionary).get("wallet", {})
	return w if w is Dictionary else {}

## Slot icon texture: the catalog's icon path when it loads, else
## the shared deterministic PixelUi placeholder swatch.
static func icon_texture(item_id: StringName) -> Texture2D:
	var icon_path := String(def(item_id).get("icon", ""))
	if icon_path != "" and ResourceLoader.exists(icon_path):
		var tex := load(icon_path) as Texture2D
		if tex != null:
			return tex
	return PixelUi.placeholder_icon(item_id)
