shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

uniform vec3 tint : source_color;
uniform float age : hint_range(0.0, 1.0) = 0.0;
uniform bool warning = false;
uniform bool persistent = false;
uniform float points = 8.0;

float line(float d, float width) {
	float aa = max(0.002, fwidth(d) * 0.6);
	return 1.0 - smoothstep(width - aa, width + aa, abs(d));
}

void fragment() {
	vec2 p = (UV - 0.5) * 2.1;
	float r = length(p);
	float a = atan(p.y, p.x + 0.00001);
	float t = persistent ? TIME * 0.45 : age;
	float phase = (a + t * 0.42) / TAU * points;
	float x = abs(fract(phase + 0.5) - 0.5);
	float pulse = 0.5 + 0.5 * cos(t * TAU * 3.0);
	// The outer edge stays at the gameplay radius throughout the animation.
	float rim = line(r - 0.988, 0.012) + line(r - 0.932, 0.004);
	float marks = line(x * 0.54 + abs(r - 0.81) - 0.096, 0.011);
	marks += line(abs(r - 0.81) + x * 0.47, 0.041);
	marks += line(r - 0.81, 0.006) * smoothstep(0.21, 0.26, x);
	float chevrons = line(r - 0.58 - 0.19 * x, 0.012) * (1.0 - smoothstep(0.21, 0.25, x));
	float front = warning ? 0.97 * (1.0 - t) : 1.0 - pow(1.0 - t, 3.0);
	float wave = persistent ? 0.0 : line(r - front, 0.014);
	float center = line(r - 0.23, 0.01) + line(abs(p.x) + abs(p.y) - 0.18, 0.012);
	float ink = rim + marks + wave + chevrons + center;
	float glow = exp(-21.0 * abs(r - 0.96)) + exp(-24.0 * abs(r - front));
	float fade = (warning || persistent) ? 1.0 : 1.0 - smoothstep(0.57, 1.0, t);
	float fill = (warning ? 0.21 + pulse * 0.14 : 0.095) * (1.0 - smoothstep(0.94, 1.0, r));
	ALBEDO = mix(tint, vec3(1.0, 0.97, 0.83), clamp(ink * 0.59 + wave * 0.35, 0.0, 1.0));
	ALPHA = clamp(fill + glow * 0.54 + ink, 0.0, 1.0) * fade;
}
