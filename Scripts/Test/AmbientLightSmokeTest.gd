extends SceneTree

var _scene: Node
var _frames := 0
var _failures: Array[String] = []

func _initialize() -> void:
	_scene = load("res://Scenes/Main/Main.tscn").instantiate()
	root.add_child(_scene)

func _process(_delta: float) -> bool:
	_frames += 1
	if _frames < 3:
		return false
	_run_checks()
	_report()
	quit()
	return true

func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)

func _run_checks() -> void:
	var bootstrap := _scene.get_node_or_null("WorldBootstrap")
	_expect(bootstrap != null, "Main scene is missing WorldBootstrap")
	if bootstrap == null:
		return
	var ambient := bootstrap.get_node_or_null("AmbientLight") as CanvasLayer
	_expect(ambient != null, "WorldBootstrap has no AmbientLight child")
	if ambient == null:
		return
	# Must sit above the root canvas (world sprites) but below every UI
	# CanvasLayer — the lowest UI layer in the game is CombatUI = 5.
	_expect(ambient.layer > 0 and ambient.layer < 5,
		"AmbientLight layer %d is not between world and UI" % ambient.layer)
	var grade := ambient.get_node_or_null("Grade") as ColorRect
	_expect(grade != null, "AmbientLight has no Grade ColorRect")
	if grade == null:
		return
	_expect(grade.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"Grade rect would swallow mouse input")
	# The multiply lives in the shader's render_mode (CanvasItem has
	# no blend_mode property — that's CanvasItemMaterial).
	var material := grade.material as ShaderMaterial
	_expect(material != null, "Grade rect has no ShaderMaterial")
	if material == null:
		return
	_expect(material.shader != null
		and material.shader.resource_path == "res://Shaders/AmbientLight.gdshader",
		"Grade material is not AmbientLight.gdshader")
	if material.shader != null:
		_expect(material.shader.code.contains("blend_mul"),
			"AmbientLight shader is missing render_mode blend_mul")
	var top: Variant = material.get_shader_parameter(&"top_color")
	var bottom: Variant = material.get_shader_parameter(&"bottom_color")
	_expect(top is Color, "top_color uniform missing or wrong type")
	_expect(bottom is Color, "bottom_color uniform missing or wrong type")
	if top is Color and bottom is Color:
		_expect(top != bottom, "top_color and bottom_color should differ")

func _report() -> void:
	if _failures.is_empty():
		print("AMBIENT_LIGHT_SMOKE: OK")
	else:
		for failure in _failures:
			push_error("AMBIENT_LIGHT_SMOKE: " + failure)
		print("AMBIENT_LIGHT_SMOKE: FAIL (%d failures)" % _failures.size())
