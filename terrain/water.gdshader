shader_type spatial;
render_mode blend_mix, depth_draw_never, diffuse_burley, specular_schlick_ggx;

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
	float warp = sin(world_xz.y * 0.083 + 1.6 * sin(world_xz.x * 0.068));
	float wave = sin(dot(world_xz, vec2(0.59, 0.67)) + 2.1 * warp + TIME * 0.72);
	float gust = 0.5 + 0.5 * sin(dot(world_xz, vec2(0.080, -0.105)) + warp - TIME * 0.16);
	float ripple = smoothstep(0.51, 0.98, wave) * gust;
	vec3 water = mix(shallow_color, deep_color, deep) * mix(0.93, 1.04, gust);
	ALBEDO = mix(water, ripple_color, ripple * mix(0.105, 0.052, deep));
	ALPHA = surface * mix(0.36, 0.97, deep);
	ROUGHNESS = 0.42;
	SPECULAR = 0.32;
}
