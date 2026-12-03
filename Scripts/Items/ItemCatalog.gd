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
##                 (empty until real item art lands)
##   stack_max     int        — max count per slot stack; 1 means
##                 the item is NON-stackable and every unit takes
##                 its own slot
##   properties    Dictionary — free-form future stats (equipment
##                 bonuses, consumable effects, recipe inputs...)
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
