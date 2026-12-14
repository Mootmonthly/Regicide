shader_type spatial;
render_mode cull_disabled;

// Keep both sides of a tuft lit like the ground, including in shadow.
void fragment() {
	NORMAL = mat3(VIEW_MATRIX) * vec3(0.0, 1.0, 0.0);
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}
