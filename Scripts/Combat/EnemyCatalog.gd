class_name EnemyCatalog
extends RefCounted

## Static catalog of spawnable enemy types. Data only — no state, no
## nodes. Administration Mode's enemy catalogue (FloorEditor, R key)
## lists these ids; FloorRoomSpec.enemy_spawns stores {"enemy": id,
## "count": n} entries that CombatManager's spawn director tops up.
##
## Enemy def fields:
##   id           StringName — stable id used by specs and saves
##   display_name String     — UI label and Combatant display name
##   root         String     — art pack root (same layout as
##                 CombatEnemy.ENEMY_ROOT; missing art falls back to
##                 CombatEnemy.FALLBACK_ROOT inside CombatEnemy)
##   hp           int        — Combatant HP when the fight starts
##   attack_range int        — Chebyshev cells the attack reaches
##                 (1 = melee adjacency, the classic profile)
##   attack_damage int      — damage per hit (absent = the resolver's
##                 flat ATTACK_DAMAGE)
##   attacks_per_turn int   — swings per turn in the default melee AI
##                 (absent = 1; act_used gates only the first swing)
##   move_budget  int        — cells per turn (absent = 4)
##   ai           StringName — &"hit_and_run" shoots then retreats to
##                 the farthest reachable cell; &"support" heals the
##                 most wounded living ally on its first turn and
##                 every heal_every turns after (heal_amount HP),
##                 then fights like a normal attacker;
##                 absent = melee approach-and-hold
##   heal_amount  int        — HP restored per support proc
##   heal_every   int        — own turns between support procs
##   blocks_tall  int        — visual height in blocks for UI
##                 portraits (absent = 1; combat logic uses the
##                 foe's own height_units, this is cosmetic only)
##   loot         Array      — drop table rolled once per kill:
##                 [{"item": item_id or [item_ids], "chance": 0..1,
##                   "min": n, "max": n}] — an item LIST picks one
##                 id at random ("any tooth"); counts accumulate
##                 into the victory chest's payload
##
## Fields beyond hp/art/name are optional — legacy defs keep the
## original melee behavior.

const SLIME := &"slime"
const CRAWLER := &"crawler"
const GREEN_SLIME := &"baby_green_slime"
const WHITE_SLIME := &"baby_white_slime"

## Shared slime drops: 1-2 bronze coins every kill, plus a 10%
## shot at ONE random bloody tooth (the four sprites are cosmetic
## variants of the same currency).
const SLIME_LOOT := [
	{"item": &"bronze_coin", "chance": 1.0, "min": 1, "max": 2},
	{"item": [&"bloody_canine_tooth", &"bloody_incisor_tooth",
		&"bloody_molar_tooth", &"bloody_premolar_tooth"],
		"chance": 0.1, "min": 1, "max": 1},
]

const ENEMIES := {
	SLIME: {
		"display_name": "Slime",
		"root": "res://Assets/Enemies/baby blue slime",
		"hp": 8,
		"attack_damage": 4,
		"attacks_per_turn": 2,
		"move_budget": 3,
		"blocks_tall": 1,
		"loot": SLIME_LOOT + [
			{"item": &"glass_of_blue_slime_water", "chance": 0.8, "min": 1, "max": 1},
		],
	},
	CRAWLER: {
		"display_name": "Crawler",
		"root": "res://Assets/Enemies/crawler",
		"hp": 12,
		"blocks_tall": 1,
		"loot": [
			{"item": &"bronze_coin", "chance": 0.5, "min": 1, "max": 3},
			{"item": &"bloody_canine_tooth", "chance": 0.35, "min": 1, "max": 1},
		],
	},
	GREEN_SLIME: {
		"display_name": "Baby Green Slime",
		"root": "res://Assets/Enemies/baby green slime",
		"hp": 6,
		"attack_range": 3,
		"attack_damage": 1,
		"move_budget": 3,
		"ai": &"hit_and_run",
		"blocks_tall": 1,
		"loot": SLIME_LOOT + [
			{"item": &"dirty_ball_of_bog", "chance": 0.8, "min": 1, "max": 1},
		],
	},
	WHITE_SLIME: {
		"display_name": "Baby White Slime",
		"root": "res://Assets/Enemies/baby white slime",
		"hp": 6,
		"attack_range": 2,
		"attack_damage": 1,
		"move_budget": 2,
		"ai": &"support",
		"heal_amount": 4,
		"heal_every": 2,
		"blocks_tall": 1,
		"loot": SLIME_LOOT + [
			{"item": &"cookie_with_cream", "chance": 0.8, "min": 1, "max": 1},
		],
	},
}

static func def(enemy_id: StringName) -> Dictionary:
	return ENEMIES.get(enemy_id, {})

static func has(enemy_id: StringName) -> bool:
	return ENEMIES.has(enemy_id)

static func ids() -> Array[StringName]:
	var result: Array[StringName] = []
	for key in ENEMIES:
		result.append(key)
	return result

static func display_name(enemy_id: StringName) -> String:
	return str(def(enemy_id).get("display_name", "Enemy"))

static func root(enemy_id: StringName) -> String:
	return str(def(enemy_id).get("root", ""))

static func hp(enemy_id: StringName) -> int:
	return int(def(enemy_id).get("hp", 8))

## Drop table for the enemy — [] when the def has no loot.
static func loot_table(enemy_id: StringName) -> Array:
	return def(enemy_id).get("loot", [])
