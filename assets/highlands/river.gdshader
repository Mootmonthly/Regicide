shader_type spatial;
render_mode cull_disabled;

uniform sampler2D ripples : repeat_enable, filter_linear_mipmap;
varying vec2 surface;

void vertex() {
	surface = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

void fragment() {
	vec2 uv = surface * vec2(0.035, 0.12);
	float a = texture(ripples, uv + vec2(TIME * 0.025, TIME * 0.012)).r;
	float b = texture(ripples, uv * 1.7 - vec2(0.0, TIME * 0.026)).r;
	float wave = a + b - 1.0;
	float glint = smoothstep(0.34, 0.52, wave);
	float fresnel = pow(1.0 - abs(dot(NORMAL, VIEW)), 3.0);
	ALBEDO = mix(vec3(0.055, 0.37, 0.42), vec3(0.42, 0.73, 0.78), fresnel + 0.32 * wave);
	EMISSION = vec3(0.52, 0.69, 0.7) * glint;
	ROUGHNESS = 0.29;
	ALPHA = 0.76 + 0.2 * fresnel;
}
