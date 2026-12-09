// Brown mackerel tabby stripes in model space (the cat faces +Z in Godot).
shader_type spatial;
uniform vec3 light_col : source_color = vec3(0.44, 0.37, 0.28);
uniform vec3 dark_col : source_color = vec3(0.1, 0.08, 0.06);
varying vec3 mpos;
void vertex() { mpos = VERTEX; }
void fragment() {
	float stripe = sin(mpos.z * 150.0 + sin(mpos.y * 40.0) * 1.5 + abs(mpos.x) * 45.0);
	float rings = sin(length(mpos.xz - vec2(0.0, 0.25)) * 160.0);
	float m = smoothstep(0.2, 0.7, stripe) * 0.8 + smoothstep(0.6, 0.95, rings) * 0.3 * step(0.32, mpos.y);
	ALBEDO = mix(light_col, dark_col, clamp(m, 0.0, 1.0));
	ROUGHNESS = 0.85;
}
