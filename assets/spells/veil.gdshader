shader_type spatial;
render_mode unshaded, depth_draw_never;

uniform vec3 tint : source_color;
uniform bool ward = false;
varying vec3 local;

void vertex() {
	local = VERTEX;
}

void fragment() {
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.4);
	float sweep = pow(0.5 + 0.5 * sin(local.y * 7.0 - TIME * 3.3), 12.0);
	float seam = 0.0;
	if (ward) {
		// Interlocking diamonds on the curved shield.
		vec2 grid = UV * vec2(14.0, 7.0);
		vec2 d = abs(fract(vec2(grid.x + grid.y, grid.x - grid.y)) - 0.5);
		seam = (1.0 - smoothstep(0.0, 0.048, min(d.x, d.y))) * (0.29 + sweep);
	}
	ALBEDO = mix(tint, vec3(0.87, 1.0, 1.0), rim + 0.38 * sweep);
	ALPHA = clamp((ward ? 0.06 : 0.42) + 0.76 * rim + sweep * 0.14 + seam, 0.0, 1.0);
}
