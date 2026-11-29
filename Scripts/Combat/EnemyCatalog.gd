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
##
## Attack damage stays the resolver's flat ATTACK_DAMAGE for every
## enemy — per-type damage is not modeled yet.

const SLIME := &"slime"
const CRAWLER := &"crawler"

const ENEMIES := {
	SLIME: {
		"display_name": "Slime",
		"root": "res://Assets/Enemies/baby blue slime",
		"hp": 8,
	},
	CRAWLER: {
		"display_name": "Crawler",
		"root": "res://Assets/Enemies/crawler",
		"hp": 12,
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
