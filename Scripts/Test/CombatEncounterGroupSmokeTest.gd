extends SceneTree
## Consolidated runner for the combat-encounter cluster: hosts
## CombatEncounterSmokeTestModule, MultiEnemyCombatSmokeTestModule,
## CombatHotbarSmokeTestModule, EnemyWanderSmokeTestModule and
## DebugChatSmokeTestModule inside ONE Godot process so the cluster
## pays a single engine startup instead of five. Each module still
## reports under its own name ([Name] OK/FAILED); the group marker
## printed last is COMBAT_ENCOUNTER_GROUP_SMOKE, which run_tests.sh
## greps.
##
##   godot --headless --path . -s res://Scripts/Test/CombatEncounterGroupSmokeTest.gd
##   godot --headless --path . -s res://Scripts/Test/CombatEncounterGroupSmokeTest.gd -- reverse
##     ^ runs members in reverse order (state-isolation check)

const SmokeTestModule := preload("res://Scripts/Test/SmokeTestModule.gd")

const MODULES := [
	preload("res://Scripts/Test/CombatEncounterSmokeTestModule.gd"),
	preload("res://Scripts/Test/MultiEnemyCombatSmokeTestModule.gd"),
	preload("res://Scripts/Test/CombatHotbarSmokeTestModule.gd"),
	preload("res://Scripts/Test/EnemyWanderSmokeTestModule.gd"),
	preload("res://Scripts/Test/DebugChatSmokeTestModule.gd"),
]

## Frames left between modules so queue_free'd fixture rooms and
## managers finish exiting before the next module's initialize().
const SETTLE_FRAMES := 2
## Safety cap per module — a stuck module fails instead of hanging
## the whole group.
const MAX_MODULE_FRAMES := 5000

var _order: Array = []
var _index := 0
var _module
var _module_frames := 0
var _settle := 0
var _results: Array[bool] = []
var _statics_snapshot: Dictionary = {}

func _initialize() -> void:
	_order = MODULES.duplicate()
	if OS.get_cmdline_user_args().has("reverse"):
		_order.reverse()

func _process(delta: float) -> bool:
	if _module == null:
		if _settle > 0:
			_settle -= 1
			# Restore protected statics only after teardown AND the
			# settle frames — _exit_tree save hooks must still see the
			# finished module's scratch dirs.
			if _settle == 0 and not _statics_snapshot.is_empty():
				SmokeTestModule.restore_statics(_statics_snapshot)
				_statics_snapshot = {}
			return false
		if _index >= _order.size():
			_report()
			quit()
			return true
		_statics_snapshot = SmokeTestModule.snapshot_statics()
		_module = _order[_index].new()
		_module.tree = self
		_module.group_mode = true
		_module.initialize()
		_index += 1
		_module_frames = 0
		return false
	_module_frames += 1
	var done := false
	if _module_frames > MAX_MODULE_FRAMES:
		if _module_frames == MAX_MODULE_FRAMES + 1:
			_module.failures.append(
				"module did not finish within %d frames" % MAX_MODULE_FRAMES)
		done = true
	else:
		done = _module.process(delta)
	if done:
		_module.report()
		_results.append(_module.failures.is_empty())
		_module.teardown()
		_module = null
		_settle = SETTLE_FRAMES
	return false

func _report() -> void:
	var failed := 0
	for ok in _results:
		if not ok:
			failed += 1
	if failed == 0:
		print("COMBAT_ENCOUNTER_GROUP_SMOKE: OK")
	else:
		print("COMBAT_ENCOUNTER_GROUP_SMOKE: FAILED (%d)" % failed)
