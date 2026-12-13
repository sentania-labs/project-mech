shader_type spatial;
render_mode diffuse_lambert, specular_disabled;

#include "res://terrain/noise.gdshaderinc"

uniform vec3 grass_dark : source_color = vec3(0.27, 0.35, 0.21);
uniform vec3 grass_light : source_color = vec3(0.37, 0.42, 0.25);
uniform vec3 high_grass : source_color = vec3(0.42, 0.43, 0.28);
uniform vec3 pale_sand : source_color = vec3(0.60, 0.55, 0.40);
uniform vec3 clay : source_color = vec3(0.40, 0.32, 0.21);
uniform vec3 wet_silt : source_color = vec3(0.22, 0.25, 0.17);
uniform vec3 stone_dark : source_color = vec3(0.26, 0.26, 0.24);
uniform vec3 stone_light : source_color = vec3(0.52, 0.50, 0.44);
uniform sampler2D rock_fractures : filter_linear_mipmap, repeat_enable;
uniform float water_level = 0.0;

varying vec3 world_position;
varying vec3 world_normal;

float fracture_face(vec2 uv, vec2 dx, vec2 dy) {
	float distance_to_crack = textureGrad(rock_fractures, uv, dx, dy).r;
	return smoothstep(0.012, 0.19, distance_to_crack);
}

float fracture_pattern(vec3 point, vec3 normal, vec3 dx, vec3 dy) {
	vec3 weights = abs(normal);
	weights *= weights;
	weights *= weights;
	weights /= weights.x + weights.y + weights.z;
	return dot(weights, vec3(
		fracture_face(point.zy + vec2(0.33, 0.24), dx.zy, dy.zy),
		fracture_face(point.xz, dx.xz, dy.xz),
		fracture_face(point.xy + vec2(0.59, 0.72), dx.xy, dy.xy)));
}

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = MODEL_NORMAL_MATRIX * NORMAL;
}

void fragment() {
	vec3 macro_normal = normalize(world_normal);
	float slope = length(macro_normal.xz);
	float elevation = world_position.y - water_level;
	vec2 map_position = world_position.xz;
	float patches = noise_grid(map_position * 0.033 + vec2(8.5, 19.7));
	float tufts = noise_grid(map_position * 0.19);
	vec3 dx = dFdx(VERTEX);
	vec3 dy = dFdy(VERTEX);
	float pixel_span = max(length(dx), length(dy));
	float grain = 0.5;
	if (pixel_span < 0.52) {
		float fine = 1.0 - smoothstep(0.16, 0.52, pixel_span);
		grain = mix(0.5, noise_grid(map_position * 1.8), fine);
	}

	float grass_tone = 0.47 + 0.21 * (patches - 0.5) + 0.23 * (tufts - 0.5)
		+ 0.26 * (grain - 0.5) + 0.15 * smoothstep(12.0, 52.0, elevation);
	vec3 grass = mix(grass_dark, grass_light, grass_tone);
	grass = mix(grass, high_grass, 0.27 * smoothstep(30.0, 84.0, elevation));
	grass *= 0.92 + 0.09 * tufts + 0.10 * smoothstep(6.0, 51.0, elevation);
	float worn = smoothstep(0.16, 0.46, slope) * smoothstep(0.56, 0.77, patches);
	vec3 ground = mix(grass, clay, worn * 0.28);

	// Sand gathers in broader pockets on shallow banks. Wet silt darkens the waterline.
	float sand_pockets = smoothstep(0.20, 0.77, 0.78 * patches + 0.22 * tufts);
	float beach_height = mix(0.42, 4.9, sand_pockets) * mix(1.0, 0.54, slope);
	float beach = (1.0 - smoothstep(0.08, beach_height, elevation))
		* mix(0.32, 0.94, sand_pockets);
	vec3 soil = mix(clay, pale_sand, sand_pockets) * mix(0.91, 1.07, grain);
	ground = mix(ground, soil, beach);
	float moist = 1.0 - smoothstep(-0.26, mix(0.10, 0.84, tufts), elevation);
	ground = mix(ground, mix(wet_silt, clay, 0.55 * sand_pockets),
		moist * mix(0.43, 0.77, tufts));

	float exposed = smoothstep(0.37, 0.63, slope + 0.051 * (patches - 0.5)
		+ 0.071 * smoothstep(32.0, 84.0, elevation));
	exposed *= smoothstep(0.0, 5.5, elevation);
	vec3 rock_point = (world_position + vec3(1.8 * tufts, 1.4 * patches, 1.9 * (tufts - patches)))
		/ 43.0;
	vec3 rock_dx = dFdx(rock_point);
	vec3 rock_dy = dFdy(rock_point);
	float relief = 0.0;
	if (exposed > 0.0) {
		float blocks = fracture_pattern(rock_point, macro_normal, rock_dx, rock_dy);
		float contrast = 1.0 - 0.50 * smoothstep(0.34, 1.2, pixel_span);
		float cracks = (1.0 - blocks) * mix(0.39, 1.0, smoothstep(0.28, 0.76, tufts));
		float rock_tone = 0.53 + 0.22 * (patches - 0.5) + 0.24 * (tufts - 0.5)
			- 0.28 * cracks * contrast;
		ground = mix(ground, mix(stone_dark, stone_light, rock_tone), exposed);
		relief -= 0.12 * cracks * exposed;
	}
	ALBEDO = ground;

	// Differentiate before branching so adjacent pixels can share their relief samples.
	vec2 relief_change = vec2(dFdx(relief), dFdy(relief));
	if (exposed > 0.0 && pixel_span < 1.12) {
		vec3 across = cross(dy, NORMAL);
		vec3 along = cross(NORMAL, dx);
		float determinant = dot(dx, across);
		vec3 gradient = relief_change.x * across + relief_change.y * along;
		float bump = 1.0 - smoothstep(0.34, 1.12, pixel_span);
		NORMAL = normalize(NORMAL * max(abs(determinant), 0.00001)
			- gradient * bump * sign(determinant));
	}
	ROUGHNESS = 0.94;
}
