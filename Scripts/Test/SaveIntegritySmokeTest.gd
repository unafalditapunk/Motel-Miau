extends SceneTree
## Standalone entry point for the save integrity smoke checks — the
## assertions live in SaveIntegritySmokeTestModule.gd so
## RoomGraphGroupSmokeTest.gd can run them inside one shared
## process. Run directly for a single-test or debugging pass:
##   godot --headless --path . -s res://Scripts/Test/SaveIntegritySmokeTest.gd

const ModuleScript := preload("res://Scripts/Test/SaveIntegritySmokeTestModule.gd")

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
