shader_type spatial;
render_mode diffuse_lambert, specular_disabled;

uniform vec3 grass_dark : source_color = vec3(0.19, 0.27, 0.15);
uniform vec3 grass_light : source_color = vec3(0.43, 0.47, 0.27);
uniform vec3 high_grass : source_color = vec3(0.52, 0.49, 0.32);
uniform vec3 dirt_dark : source_color = vec3(0.30, 0.25, 0.17);
uniform vec3 dirt_light : source_color = vec3(0.60, 0.51, 0.38);
uniform vec3 stone_dark : source_color = vec3(0.23, 0.24, 0.23);
uniform vec3 stone_light : source_color = vec3(0.54, 0.52, 0.46);
uniform float water_level = 0.0;

varying vec3 world_position;
varying vec3 world_normal;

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

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
}

void fragment() {
	vec2 map_position = world_position.xz;
	float patches = noise_grid(map_position * 0.021);
	float clumps = noise_grid(map_position * 0.085 + vec2(16.2, 14.7));
	float grain = noise_grid(map_position * 0.90);
	float texture_value = 0.55 * patches + 0.29 * clumps + 0.16 * grain;
	float elevation = world_position.y - water_level;
	float steepness = 1.0 - normalize(world_normal).y;

	vec3 grass = mix(grass_dark, grass_light, smoothstep(0.15, 0.83, texture_value));
	grass = mix(grass, high_grass, 0.57 * smoothstep(31.0, 81.0, elevation));
	vec3 dirt = mix(dirt_dark, dirt_light, texture_value);
	float track_center = -259.0 + 19.0 * sin(map_position.x * 0.015)
		+ 16.0 * sin(map_position.x * 0.025);
	float track_distance = abs(map_position.y - track_center) + (clumps - 0.5) * 3.0;
	float track = (1.0 - smoothstep(1.65, 4.4, track_distance)) * (0.66 + 0.22 * clumps);
	float worn = max(track, 0.55 * smoothstep(0.57, 0.79, texture_value));
	float bank = 1.0 - smoothstep(0.1, 2.9, elevation + (clumps - 0.5) * 2.4);
	vec3 ground = mix(grass * mix(0.85, 1.0, smoothstep(1.5, 14.0, elevation)),
		dirt, max(worn, bank));
	ground = mix(ground, dirt_dark, 0.34 * smoothstep(-0.2, 3.5, -elevation));

	float strata = 0.5 + 0.5 * sin(elevation * 0.43 + map_position.x * 0.115
		+ map_position.y * 0.041 + clumps * 2.6);
	vec3 rock = mix(stone_dark, stone_light, 0.37 * strata + 0.32 * grain + 0.31 * patches);
	float exposed = smoothstep(0.045, 0.151, steepness + 0.064 * (clumps - 0.5)
		+ 0.030 * smoothstep(40.0, 85.0, elevation));
	ALBEDO = mix(ground, rock, exposed * smoothstep(-1.0, 5.0, elevation));
	ROUGHNESS = 0.94;
}
