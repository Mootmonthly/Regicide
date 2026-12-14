shader_type spatial;

uniform sampler2D meadow : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float water_level;
varying vec2 ground;
varying float elevation;

void vertex() {
	ground = VERTEX.xz;
	elevation = VERTEX.y - water_level;
}

void fragment() {
	// Offset, rotated samples break up recognizable repeats across the hills.
	vec3 short_grass = texture(meadow, ground / 5.5).rgb;
	vec3 patches = texture(meadow, mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * ground / 27.0).rgb;
	vec3 turf = mix(short_grass, patches, 0.32);
	float value = dot(turf, vec3(0.3, 0.6, 0.1));
	vec3 detail = mix(vec3(value), turf, 0.36);
	// A damp strand follows the actual waterline on the generated map.
	float bank = elevation + (short_grass.g - 0.5) * 0.48;
	vec3 sand = mix(vec3(0.28, 0.22, 0.2), vec3(0.68, 0.53, 0.34), smoothstep(0.0, 0.18, bank));
	ALBEDO = mix(sand * (0.52 + value), COLOR.rgb * detail * 2.0, smoothstep(0.17, 0.51, bank));
	ROUGHNESS = 1.0;
	SPECULAR = 0.15;
}
