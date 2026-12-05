shader_type canvas_item;

// Unified per-room material: neighbor deemphasis + room lighting.
// One ShaderMaterial instance per room (see RoomVisuals), applied to
// every sprite in the room via Room.set_deemphasis — so lighting
// travels WITH each sprite and tall sprites/walls grade correctly,
// unlike a screen-space overlay.
//
// Lighting model (evaluated per pixel, before deemphasis):
//   - sky_grade=1  → multiply by the day/night gradient at this
//     pixel's screen Y (outdoor rooms follow time + weather).
//   - mood_tint     → constant multiply for interior moods
//     (cozy dim / dark near-black); white = no mood.
//   - lamp pools    → additive warm pools around lamp furniture,
//     computed from each pixel's WORLD position (unprojected through
//     the camera uniforms) so light lands on floor AND sprites.
// Building rooms never get this material at all → always bright.

uniform float saturation : hint_range(0.0, 1.0) = 0.2;
uniform float brightness : hint_range(0.0, 2.0) = 0.65;
uniform float alpha : hint_range(0.0, 1.0) = 1.0;
uniform float blur : hint_range(0.0, 4.0) = 2.0;
uniform float strength : hint_range(0.0, 1.0) = 1.0;

// --- Room lighting uniforms (RoomVisuals._configure_room_mat) ---
uniform float sky_grade : hint_range(0.0, 1.0) = 0.0;
uniform float mood_active : hint_range(0.0, 1.0) = 0.0;
uniform vec4 mood_tint : source_color = vec4(1.0);
uniform vec4 grade_top : source_color = vec4(1.0);
uniform vec4 grade_bottom : source_color = vec4(1.0);
// Outdoor-only vibrance: after the sky multiply, push pixels away
// from their luma so sprites keep color punch instead of washing
// out under the grade. 1.0 = neutral, >1 = more saturated.
uniform float grade_vibrance : hint_range(0.5, 2.0) = 1.0;
uniform float screen_height_px = 1080.0;
// Static block-light level baked per sprite by RoomVisuals: sprites
// near a lamp get their own material with light_level 1-8, which
// lerps the ambient multiplier toward warm white (8 = clear sprite,
// 0 = pure ambient). The lamp sprite itself uses a fully exempt
// material instead.
uniform float light_level : hint_range(0.0, 8.0) = 0.0;
// Camera unprojection for lamp pools: world = cam_center +
// (screen_px - view/2) / cam_zoom — same math AmbientLight used.
uniform vec2 cam_center = vec2(0.0);
uniform float cam_zoom = 1.0;
const int MAX_LAMPS = 8;
uniform vec4 lamp_pos[MAX_LAMPS];   // xy = world px, z = radius
uniform vec4 lamp_col[MAX_LAMPS];   // rgb = color * energy
uniform int lamp_count = 0;

// Per-vertex screen position (canvas px, top-left origin) — drives
// both the sky gradient's screen-Y and the world unprojection.
varying vec2 frag_screen_px;
// Vertex color WITHOUT the texture: fragment()'s input COLOR already
// contains texture*vertex_color, so tex*COLOR would square the
// texture and darken every sprite. Pass COLOR through a varying.
varying vec4 vtx_color;

void vertex() {
	vec4 world = MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0);
	vec4 canvas = CANVAS_MATRIX * world;
	frag_screen_px = canvas.xy;
	vtx_color = COLOR;
}

void fragment() {
	vec4 tex = texture(TEXTURE, UV);
	if (blur * strength > 0.001) {
		vec2 px = TEXTURE_PIXEL_SIZE * blur * strength;
		vec4 acc = tex * 4.0;
		acc += texture(TEXTURE, UV + vec2(px.x, 0.0)) * 2.0;
		acc += texture(TEXTURE, UV - vec2(px.x, 0.0)) * 2.0;
		acc += texture(TEXTURE, UV + vec2(0.0, px.y)) * 2.0;
		acc += texture(TEXTURE, UV - vec2(0.0, px.y)) * 2.0;
		acc += texture(TEXTURE, UV + px);
		acc += texture(TEXTURE, UV - px);
		acc += texture(TEXTURE, UV + vec2(px.x, -px.y));
		acc += texture(TEXTURE, UV + vec2(-px.x, px.y));
		tex = acc / 16.0;
	}
	vec4 color = tex * vtx_color;

	// Room lighting: the ambient multiplier is mood tint (interiors)
	// or the day/night sky gradient at this pixel's screen-Y, then
	// lerped toward warm white by this sprite's static light level.
	vec3 ambient = vec3(1.0);
	bool sky = false;
	if (mood_active > 0.5) {
		ambient = mood_tint.rgb;
	} else if (sky_grade > 0.5) {
		sky = true;
		float sy = clamp(frag_screen_px.y / max(screen_height_px, 1.0), 0.0, 1.0);
		ambient = mix(grade_top.rgb, grade_bottom.rgb, sy);
	}
	ambient = mix(ambient, vec3(1.0, 0.96, 0.85), clamp(light_level * 0.125, 0.0, 1.0));
	color.rgb *= ambient;
	if (sky) {
		float gl = dot(color.rgb, vec3(0.299, 0.587, 0.114));
		color.rgb = mix(vec3(gl), color.rgb, grade_vibrance);
	}

	// Lamp pools: reconstruct this pixel's world position and add a
	// radial warm pool per lamp. Additive AFTER the mood multiply so
	// lamps genuinely brighten dark rooms.
	if (lamp_count > 0) {
		vec2 view_px = 1.0 / SCREEN_PIXEL_SIZE;
		vec2 world = cam_center + (frag_screen_px - view_px * 0.5) / max(cam_zoom, 0.001);
		vec3 pool = vec3(0.0);
		for (int i = 0; i < MAX_LAMPS; i++) {
			if (i >= lamp_count) {
				break;
			}
			float d = distance(world, lamp_pos[i].xy);
			float fall = 1.0 - smoothstep(lamp_pos[i].z * 0.25, lamp_pos[i].z, d);
			pool += lamp_col[i].rgb * fall * fall;
		}
		color.rgb += pool;
	}

	// Neighbor deemphasis last: desat/dim/alpha apply to the fully
	// lit result so a dimmed room dims its lamps too.
	float luma = dot(color.rgb, vec3(0.299, 0.587, 0.114));
	// strength=0 must be TRUE identity now: outdoor/cozy/dark rooms
	// keep this material permanently for lighting, so any residual
	// desat at zero strength would wash out the whole world. The old
	// 0.6 base only ever ran mid-tween (materials were removed at
	// strength 0); 1.0 makes the tween start clean too.
	float sat_mix = mix(1.0, saturation, pow(strength, 1.0));
	float bright_mix = mix(1.0, brightness, pow(strength, 1.0));
	color.rgb = mix(vec3(luma), color.rgb, sat_mix) * bright_mix;
	color.a *= mix(1.0, alpha, strength);
	COLOR = color;
}
