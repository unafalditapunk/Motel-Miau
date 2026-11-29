shader_type canvas_item;
render_mode blend_mul;

// Ambient light grade: multiplies world sprites by a vertical
// gradient — cool/desaturated at the top of the screen, warm at the
// bottom (late-afternoon mood). Applied via a fullscreen
// blend_mul ColorRect on a low CanvasLayer (see
// Scripts/World/AmbientLight.gd), so it never touches UI and never
// conflicts with per-sprite materials like NeighborDeemphasis.
//
// SCREEN_UV keeps the gradient locked to the screen (not the world),
// so it stays put while the camera pans/zooms. top_color/bottom_color
// are Color uniforms so a floor can retune the mood later.

uniform vec4 top_color : source_color = vec4(0.75, 0.72, 0.85, 1.0);
uniform vec4 bottom_color : source_color = vec4(1.08, 1.0, 0.88, 1.0);

void fragment() {
	vec3 tint = mix(top_color.rgb, bottom_color.rgb, SCREEN_UV.y);
	COLOR = vec4(tint, 1.0);
}
