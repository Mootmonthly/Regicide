shader_type sky;

uniform sampler2D panorama : source_color, filter_linear, repeat_disable;

void sky() {
	// Mirror the painting over two hemispheres so the horizon closes without a seam.
	float u = abs(fract(SKY_COORDS.x + 0.11) * 2.0 - 1.0);
	float v = 0.975 - asin(clamp(EYEDIR.y, -1.0, 1.0)) * 0.98;
	vec3 sky = texture(panorama, vec2(u, v)).rgb;
	sky = mix(sky, vec3(0.12, 0.37, 0.69), smoothstep(0.72, 0.99, EYEDIR.y));
	COLOR = mix(sky, vec3(0.31, 0.32, 0.38), smoothstep(0.0, 0.42, -EYEDIR.y));
}
