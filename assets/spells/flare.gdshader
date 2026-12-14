shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

uniform vec3 tint : source_color;
uniform float opacity = 1.0;
uniform bool flame = false;
uniform bool star = true;
varying float near_fade;

void vertex() {
	// Suppress flashes directly over the caster’s first-person camera.
	near_fade = smoothstep(0.25, 1.55, length(MODELVIEW_MATRIX[3].xyz));
	// Billboard in view space, preserving the local dimensions.
	vec3 scale = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), 1.0);
	POSITION = PROJECTION_MATRIX * (MODELVIEW_MATRIX[3] + vec4(VERTEX * scale, 0.0));
}

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float r = length(p);
	float a = atan(p.y, p.x + 0.0001);
	float radius = r;
	if (flame) {
		radius *= 1.0 + 0.14 * sin(a * 7.0 + TIME * 11.0) + 0.11 * cos(a * 11.0 - TIME * 17.0);
	}
	float rays = star ? pow(abs(cos(2.0 * a)), 28.0) * (1.0 - smoothstep(0.0, 0.92, r)) : 0.0;
	float inner = flame ? 0.31 : 0.14;
	float hot = 1.0 - smoothstep(0.035, inner, radius);
	float halo = pow(max(1.0 - radius, 0.0), 3.0);
	ALBEDO = mix(tint, vec3(1.0, 0.99, 0.9), min(1.0, hot + rays * 0.95));
	ALPHA = near_fade * opacity * min(1.0, halo * 1.7 + hot + rays);
}
