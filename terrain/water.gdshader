shader_type spatial;
render_mode blend_mix, depth_draw_never, diffuse_burley, specular_schlick_ggx;

#include "res://terrain/noise.gdshaderinc"

uniform vec3 shallow_color : source_color = vec3(0.31, 0.55, 0.47);
uniform vec3 deep_color : source_color = vec3(0.054, 0.22, 0.28);
uniform vec3 ripple_color : source_color = vec3(0.56, 0.71, 0.68);

varying vec2 world_xz;

void vertex() {
	world_xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

void fragment() {
	// Signed metres from the bed to the surface, interpolated over the terrain's triangles.
	float depth = UV.x;
	if (depth <= 0.0) {
		discard;
	}
	float deep = smoothstep(0.5, 10.5, depth);
	float surface = smoothstep(0.02, 0.85, depth);
	vec2 wind = vec2(dot(world_xz, vec2(0.86, 0.51)), dot(world_xz, vec2(-0.51, 0.86)));
	float gust = noise_grid(world_xz * 0.039 + vec2(TIME * 0.035, -TIME * 0.018));
	float wave = noise_grid(wind * vec2(0.24, 0.81) + vec2(gust * 1.25, -TIME * 0.22));
	float cross_wave = noise_grid(wind.yx * vec2(0.57, 0.43) + vec2(TIME * 0.16, -5.2));
	float ripple = smoothstep(0.61, 0.91, wave) * mix(0.35, 0.88, cross_wave);
	vec3 water = mix(shallow_color, deep_color, deep) * mix(0.94, 1.04, gust);
	ALBEDO = mix(water, ripple_color, ripple * mix(0.12, 0.07, deep));
	vec3 wave_normal = vec3(0.055 * (wave - 0.5), 0.0, 0.075 * (cross_wave - 0.5));
	NORMAL = normalize(NORMAL + mat3(VIEW_MATRIX) * wave_normal);
	ALPHA = surface * mix(0.36, 0.97, deep);
	ROUGHNESS = 0.42;
	SPECULAR = 0.32;
}
