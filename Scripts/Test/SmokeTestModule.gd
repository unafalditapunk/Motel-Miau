extends RefCounted
## Base class for smoke-test modules that can run either standalone
## (through a thin SceneTree wrapper such as TileSmokeTest.gd) or
## inside a consolidated group runner (TileGroupSmokeTest.gd) so a
## whole cluster shares one Godot process and pays engine startup
## once instead of once per test.
##
## Contract for subclasses:
## - initialize() runs once after `tree` is set; add all fixtures.
## - process(delta) runs once per frame; return true when the checks
##   have run — the host then calls report() and teardown().
## - teardown() frees every node the module added (group mode reuses
##   the process, so nothing may leak into the next module).
## - failures collects assertion messages via each module's own
##   _expect() helper; report() renders them.

## Set by the host before initialize() — the SceneTree whose root
## the module parents its fixtures to.
var tree: SceneTree

## Member name for group-mode reports; set by each module.
var test_name := &"?"

## Standalone report marker (e.g. &"TILE_SMOKE"); set by each module.
var marker := &"?"

## True when hosted by a group runner: report() then prints bracketed
## "[Name] ..." lines instead of the "<MARKER>_SMOKE:" line the suite
## greps for — member markers would shadow the group marker.
var group_mode := false

var failures: Array[String] = []

## Mutable class-level state that must not leak between modules
## sharing one group-runner process. Access goes through load()+
## get()/set() on each GDScript resource — no class_name dependency —
## so a renamed class fails loudly via push_error rather than being
## silently skipped, and a missing property surfaces as a null
## snapshot entry the runner can see.
const PROTECTED_STATICS := {
	"FloorSaveSystem": {
		"script": "res://Scripts/World/FloorSaveSystem.gd",
		"prop": "save_root",
	},
	"RoomSaveSystem": {
		"script": "res://Scripts/World/RoomSaveSystem.gd",
		"prop": "save_dir",
	},
	"AvatarCatalog": {
		"script": "res://Scripts/World/AvatarCatalog.gd",
		"prop": "selection_path",
	},
}

## Captures the current value of every protected static. Called by
## group runners immediately before a module's initialize().
static func snapshot_statics() -> Dictionary:
	var snap := {}
	for owner in PROTECTED_STATICS:
		var entry: Dictionary = PROTECTED_STATICS[owner]
		var script: GDScript = load(entry["script"])
		if script == null:
			push_error("SmokeTestModule: cannot load %s for static snapshot" % entry["script"])
			continue
		snap[owner] = script.get(entry["prop"])
	return snap

## Writes a snapshot back. Called by group runners after a module's
## teardown() AND its settle frames have completed, so _exit_tree
## save hooks still see the module's own scratch dirs.
static func restore_statics(snap: Dictionary) -> void:
	for owner in snap:
		var entry: Dictionary = PROTECTED_STATICS[owner]
		var script: GDScript = load(entry["script"])
		if script == null:
			push_error("SmokeTestModule: cannot load %s for static restore" % entry["script"])
			continue
		script.set(entry["prop"], snap[owner])

func initialize() -> void:
	pass

func process(_delta: float) -> bool:
	return true

func teardown() -> void:
	pass

func report() -> void:
	if group_mode:
		if failures.is_empty():
			print("[%s] OK" % test_name)
		else:
			for failure in failures:
				push_error("[%s] FAIL: %s" % [test_name, failure])
			print("[%s] FAILED (%d)" % [test_name, failures.size()])
		return
	if failures.is_empty():
		print("%s: OK" % marker)
	else:
		for failure in failures:
			push_error("%s FAIL: %s" % [marker, failure])
		print("%s: FAILED (%d)" % [marker, failures.size()])
