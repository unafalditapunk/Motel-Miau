shader_type canvas_item;
render_mode blend_mix;

// Player-hurt feedback: red vignette that pulses at the screen edges
// when the local player takes damage. Drawn on a CanvasLayer above
// the world (below CombatUI), driven by the `strength` uniform —
// CombatManager tweens it 0 -> peak -> 0 on each hit.
//
// SCREEN_UV keeps it locked to the screen like AmbientLight; the
// radial falloff leaves the center readable so the fight stays
// visible while the edges burn red.

uniform float strength : hint_range(0.0, 1.0) = 0.0;
uniform vec4 hurt_color : source_color = vec4(0.72, 0.06, 0.08, 0.7);

void fragment() {
	float aspect = SCREEN_PIXEL_SIZE.y / max(SCREEN_PIXEL_SIZE.x, 0.0001);
	float d = distance((SCREEN_UV - vec2(0.5)) * vec2(aspect, 1.0),
		vec2(0.0)) * 2.0;
	float vig = smoothstep(0.55, 1.25, d);
	COLOR = vec4(hurt_color.rgb, vig * strength * hurt_color.a);
}
