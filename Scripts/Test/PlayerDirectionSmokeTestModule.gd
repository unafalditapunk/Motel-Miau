extends "res://Scripts/Test/SmokeTestModule.gd"

## PlayerDirection smoke checks — extracted verbatim from
## PlayerDirectionSmokeTest.gd so the player-fixture group runner
## (PlayerFixtureGroupSmokeTest.gd) can host them in one process.
## PlayerDirectionSmokeTest.gd remains the standalone entry point.
##
## Boots Scenes/Test/PlayerDirectionTest.tscn: facing_direction and
## visual animation per cardinal move plus the blocked-move case. No
## save dirs or globals — teardown frees the whole fixture scene.

var _scene: Node
var _player: Player
var _frames := 0

func initialize() -> void:
	test_name = &"PlayerDirectionSmokeTest"
	marker = &"PLAYER_DIRECTION_SMOKE"
	_scene = load("res://Scenes/Test/PlayerDirectionTest.tscn").instantiate()
	tree.root.add_child(_scene)
	_player = _scene.get_node("PlayerDownRight")

func teardown() -> void:
	if is_instance_valid(_scene):
		_scene.queue_free()

func process(_delta: float) -> bool:
	_frames += 1
	if _frames < 2:
		return false
	_run_checks()
	return true

func _expect(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)

func _check_facing(expected_direction: Vector2i, expected_animation: StringName, label: String) -> void:
	_expect(_player.facing_direction == expected_direction, label + " facing_direction mismatch: " + str(_player.facing_direction))
	_expect(_player.visual.animation == expected_animation, label + " animation mismatch: " + str(_player.visual.animation))

func _run_checks() -> void:
	_player.move_duration = 0.0
	_player.buffer_movement_input = false
	_player.place_at(Vector2i(2, 4), 0.0)

	_player.request_move(Vector2i(1, 0))
	_check_facing(Vector2i(1, 0), &"idle_down_right", "grid +X")

	_player.request_move(Vector2i(0, 1))
	_check_facing(Vector2i(0, 1), &"idle_down_left", "grid +Y")

	_player.request_move(Vector2i(-1, 0))
	_check_facing(Vector2i(-1, 0), &"idle_up_left", "grid -X")

	_player.request_move(Vector2i(0, -1))
	_check_facing(Vector2i(0, -1), &"idle_up_right", "grid -Y")

	_player.place_at(Vector2i(0, 0), 0.0)
	_player.request_move(Vector2i(-1, 0))
	_check_facing(Vector2i(0, -1), &"idle_up_right", "blocked move")
