float hash_grid(vec2 cell) {
	vec3 p = fract(cell.xyx * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float noise_grid(vec2 position) {
	vec2 cell = floor(position);
	vec2 t = fract(position);
	t = t * t * (3.0 - 2.0 * t);
	return mix(mix(hash_grid(cell), hash_grid(cell + vec2(1.0, 0.0)), t.x),
		mix(hash_grid(cell + vec2(0.0, 1.0)), hash_grid(cell + vec2(1.0, 1.0)), t.x), t.y);
}
