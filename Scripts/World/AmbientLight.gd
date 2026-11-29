class_name AmbientLight
extends CanvasLayer

## Screen-space ambient light grade for the world. A fullscreen
## ColorRect with a blend_mul shader multiplies everything rendered
## below this layer — all world sprites (tiles, entities, highlights,
## placement ghost) — by the AmbientLight.gdshader vertical gradient.
##
## Layer 2 sits above the root canvas (every non-CanvasLayer world
## node) and below ALL UI CanvasLayers (CombatUI=5, panels=62+,
## TransitionOverlay=68), so HUD/panels/overlays are never tinted.
## Because it's a blend overlay instead of a CanvasItem material, it
## composes cleanly with per-sprite materials (NeighborDeemphasis,
## self_modulate) — child materials are untouched.
##
## top_color/bottom_color map to the shader uniforms; retune per floor
## later (e.g. a horror floor could use cold blue) by setting them on
## this node's exports or the material directly.

const SHADER := preload("res://Shaders/AmbientLight.gdshader")
## Above the root canvas, below the lowest UI layer (CombatUI = 5).
const LAYER_INDEX := 2

@export var top_color := Color(0.75, 0.72, 0.85)
@export var bottom_color := Color(1.08, 1.0, 0.88)

func _ready() -> void:
	layer = LAYER_INDEX
	var rect := ColorRect.new()
	rect.name = "Grade"
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var material := ShaderMaterial.new()
	material.shader = SHADER
	material.set_shader_parameter(&"top_color", top_color)
	material.set_shader_parameter(&"bottom_color", bottom_color)
	rect.material = material
	add_child(rect)
