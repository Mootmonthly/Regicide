shader_type spatial;
uniform vec3 tint : source_color;
varying vec3 rock;

void vertex() {
	rock = VERTEX;
}

void fragment() {
	// Staggered blocks with chipped edges and veins of molten gold.
	vec2 p = vec2(rock.x + rock.z, rock.y) * vec2(1.35, 2.2);
	p += 0.034 * sin(p.yx * 19.0) + 0.012 * sin(p * 73.0);
	p.x += floor(p.y) * 0.5;
	vec2 f = abs(fract(p) - 0.5);
	float edge = max(f.x, f.y);
	float stone = fract(sin(dot(floor(p), vec2(44.2, 91.3))) * 1275.43);
	float heat = 0.5 + 0.5 * sin(p.x * 3.0 + p.y + TIME * 2.0);
	ALBEDO = mix(vec3(0.17, 0.13, 0.15), vec3(0.39, 0.32, 0.29), stone) * (1.0 - 0.5 * smoothstep(0.41, 0.49, edge));
	EMISSION = tint * smoothstep(0.46, 0.5, edge) * (0.43 + heat);
	ROUGHNESS = 0.93;
}
