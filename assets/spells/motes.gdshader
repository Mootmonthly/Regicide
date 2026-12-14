shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

uniform vec3 tint : source_color;
uniform float age = 0.0;
uniform float spread = 1.0;
uniform float lift = 1.0;
uniform float size = 0.1;
uniform bool rise = false;
uniform bool shards = false;
varying float fade;

void vertex() {
	// Each instance carries a random angle, radius, height and phase.
	vec4 seed = INSTANCE_CUSTOM;
	float t = clamp(age * 1.25 - seed.w * 0.25, 0.0, 1.0);
	float angle = seed.x * TAU + (rise ? t * 0.72 : 0.0);
	float reach = spread * sqrt(seed.y) * (rise ? 1.0 : t * (1.9 - 0.9 * t));
	float height = lift * t * (0.42 + seed.z);
	if (!rise) {
		height -= lift * t * t * 0.95;
	}
	vec3 pos = vec3(cos(angle) * reach, height, sin(angle) * reach);
	vec4 eye = MODELVIEW_MATRIX * vec4(pos, 1.0);
	fade = smoothstep(0.25, 1.1, length(eye.xyz)) * smoothstep(0.0, 0.07, t) * (1.0 - smoothstep(0.45, 1.0, t));
	float spin = shards ? seed.w * TAU + 4.0 * t : 0.0;
	mat2 rot = mat2(vec2(cos(spin), sin(spin)), vec2(-sin(spin), cos(spin)));
	eye.xy += rot * VERTEX.xy * size * (0.6 + seed.w) * fade * vec2(1.0, shards ? 2.9 : 1.25);
	POSITION = PROJECTION_MATRIX * eye;
}

void fragment() {
	vec2 p = abs(2.0 * UV - 1.0);
	float d = shards ? p.x + p.y : min(p.x, p.y) * 4.0 + max(p.x, p.y);
	float core = 1.0 - smoothstep(0.24, 0.94, d);
	ALBEDO = mix(tint, vec3(1.0), core * 0.92);
	ALPHA = fade * min(1.0, core + (1.0 - smoothstep(0.0, 1.0, length(p))) * 0.76);
}
