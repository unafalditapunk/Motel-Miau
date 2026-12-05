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
// near a lamp get their own material with light_level 1-12, which
// lerps the ambient multiplier toward warm white (12 = clear sprite,
// 0 = pure ambient). The lamp sprite itself uses a fully exempt
// material instead.
uniform float light_level : hint_range(0.0, 12.0) = 0.0;
// Sun level pushed per-frame by DayNightCycle (0 at night, ramps
// to 12 through the morning, fades at dusk). For sky rooms it sets
// how far the level→color lerp reaches: lit = sunlit sky grade,
// shade = cloud-shadowed sky. At 0 the formula collapses to the
// old ambient→warm-white lamp lerp, so night is unchanged.
uniform float sun_level = 0.0;
// Camera unprojection uniforms — kept for future per-pixel world
// effects; the old analytic lamp pools were removed (block-light
// levels replaced them).
uniform vec2 cam_center = vec2(0.0);
uniform float cam_zoom = 1.0;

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
	// Interiors ALSO read the sky grade: the mood tint holds at
	// night/dawn/dusk (dim grades → day factor 0) but blends toward
	// the sky as it brightens, like sunlight through windows.
	vec3 sky_amb = vec3(1.0);
	bool has_sky = sky_grade > 0.5;
	if (has_sky) {
		float sy = clamp(frag_screen_px.y / max(screen_height_px, 1.0), 0.0, 1.0);
		sky_amb = mix(grade_top.rgb, grade_bottom.rgb, sy);
	}
	bool mood = mood_active > 0.5;
	vec3 ambient = vec3(1.0);
	if (mood) {
		float sky_luma = dot(sky_amb, vec3(0.299, 0.587, 0.114));
		float day = smoothstep(0.45, 0.9, sky_luma);
		ambient = mix(mood_tint.rgb, sky_amb, day * 0.65);
		ambient = mix(ambient, vec3(1.0, 0.96, 0.85), clamp(light_level / 12.0, 0.0, 1.0));
	} else if (has_sky) {
		// Sun-as-light: level 12 renders the full sky grade, lower
		// levels sink toward cloud shade — this is what lets cloud
		// shadows go BELOW the bright day ambient. sun_level=0
		// (night) makes lit=warm-white and shade=sky_amb, identical
		// to the old lamp lerp.
		float sun_f = clamp(sun_level / 12.0, 0.0, 1.0);
		vec3 lit = mix(vec3(1.0, 0.96, 0.85), sky_amb, sun_f);
		vec3 shade = mix(sky_amb, sky_amb * vec3(0.32, 0.37, 0.5), sun_f);
		ambient = mix(shade, lit, clamp(light_level / 12.0, 0.0, 1.0));
	} else {
		ambient = mix(vec3(1.0), vec3(1.0, 0.96, 0.85), clamp(light_level / 12.0, 0.0, 1.0));
	}
	color.rgb *= ambient;
	if (has_sky && !mood) {
		float gl = dot(color.rgb, vec3(0.299, 0.587, 0.114));
		color.rgb = mix(vec3(gl), color.rgb, grade_vibrance);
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
