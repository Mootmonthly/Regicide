shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;
uniform vec3 tint : source_color;
uniform bool stun = false;

void vertex() {
	float t = TIME * (stun ? 3.2 : 1.5);
	float a = TAU * INSTANCE_CUSTOM.x + t;
	float y = sin(a * 3.0 - t) * 0.052;
	vec3 offset = vec3(cos(a), y, sin(a)) * (stun ? 0.43 : 0.52);
	vec4 eye = MODELVIEW_MATRIX * vec4(offset, 1.0);
	eye.xy += VERTEX.xy * (stun ? vec2(0.32) : vec2(0.13, 0.42));
	POSITION = PROJECTION_MATRIX * eye;
}

void fragment() {
	vec2 p = abs(UV * 2.0 - 1.0);
	float d = stun ? min(p.x, p.y) * 3.6 + max(p.x, p.y) : p.x + p.y;
	ALBEDO = mix(tint, vec3(1.0), 1.0 - smoothstep(0.0, 0.72, d));
	ALPHA = 1.0 - smoothstep(0.68, 1.0, d);
}
