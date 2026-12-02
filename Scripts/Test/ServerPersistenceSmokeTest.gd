extends SceneTree
## Standalone entry point for the ServerPersistenceSmokeTest checks — the assertions live in
## ServerPersistenceSmokeTestModule.gd so FloorSimGroupSmokeTest.gd can run them inside one shared
## process. Run directly for a single-test or debugging pass:
##   godot --headless --path . -s res://Scripts/Test/ServerPersistenceSmokeTest.gd

const ModuleScript := preload("res://Scripts/Test/ServerPersistenceSmokeTestModule.gd")

var _module

func _initialize() -> void:
	_module = ModuleScript.new()
	_module.tree = self
	_module.initialize()

func _process(delta: float) -> bool:
	if _module.process(delta):
		_module.report()
		_module.teardown()
		quit()
		return true
	return false
