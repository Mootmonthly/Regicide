shader_type spatial;
render_mode unshaded;

uniform bool meteor = false;
varying vec3 rock;

void vertex() {
	rock = normalize(VERTEX);
	if (meteor) {
		VERTEX *= 1.0 + 0.085 * sin(dot(rock, vec3(11.0, 19.0, -13.0)));
	}
}

void fragment() {
	float rim = pow(1.0 - abs(dot(NORMAL, VIEW)), 2.0);
	vec3 p = rock * 4.0;
	float veins = abs(sin(1.7 * p.y + cos(p.x * 1.4)) + sin(p.x + p.z * 1.5) + cos(p.z));
	float flow = 0.5 + 0.5 * sin(veins * 4.0 - TIME * 9.0 + p.y);
	vec3 lava = mix(vec3(1.0, 0.18, 0.01), vec3(1.0, 0.97, 0.31), flow);
	vec3 crust = mix(vec3(0.16, 0.05, 0.08), vec3(0.44, 0.09, 0.02), flow);
	ALBEDO = meteor ? mix(lava, crust, smoothstep(0.08, 0.21, veins)) : lava;
	ALBEDO += rim * vec3(1.0, 0.42, 0.05);
}
