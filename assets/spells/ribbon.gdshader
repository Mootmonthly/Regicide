shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

uniform vec3 tint : source_color;
uniform float head = 1.0;
uniform float tail = 0.0;
uniform float width = 0.3;
uniform float opacity = 1.0;
uniform bool lightning = false;
varying float near_fade;

void vertex() {
	// Each pair of vertices shares a path point. NORMAL stores the path tangent.
	vec3 eye = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	near_fade = smoothstep(0.1, 0.95, length(eye));
	vec3 tangent = mat3(MODELVIEW_MATRIX) * NORMAL;
	vec3 side = cross(tangent, eye);
	side /= max(length(side), 0.0001);
	eye += side * width * (UV.y * 2.0 - 1.0);
	POSITION = PROJECTION_MATRIX * vec4(eye, 1.0);
}

void fragment() {
	float q = clamp(1.0 - (head - UV.x) / max(tail, 0.001), 0.0, 1.0);
	float taper = tail > 0.0 ? q : 1.0;
	float y = abs(UV.y * 2.0 - 1.0) / max(taper, 0.001);
	float core = 1.0 - smoothstep(0.055, 0.165, y);
	float glow = pow(max(1.0 - y, 0.0), 2.8);
	float edge = 1.0 - smoothstep(head, head + 0.001, UV.x);
	float pulse = lightning ? 0.83 + 0.17 * cos(TIME * 42.0 - UV.x * 13.0) : 1.0;
	ALBEDO = mix(tint, vec3(1.0), core * 0.96);
	ALPHA = min(1.0, glow * 1.35 + core) * near_fade * opacity * edge * pulse * smoothstep(0.0, 0.28, taper);
}
