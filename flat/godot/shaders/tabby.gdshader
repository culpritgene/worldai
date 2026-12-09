// Brown mackerel tabby stripes in model space (the cat faces +Z in Godot).
shader_type spatial;
uniform vec3 light_col : source_color = vec3(0.46, 0.34, 0.22);
uniform vec3 dark_col : source_color = vec3(0.12, 0.08, 0.05);
varying vec3 mpos;
void vertex() { mpos = VERTEX; }
void fragment() {
	float stripe = sin(mpos.z * 70.0 + sin(mpos.x * 25.0) * 2.0 + abs(mpos.x) * 30.0);
	float rings = sin(length(mpos.xz - vec2(0.0, 0.25)) * 90.0);
	float m = smoothstep(0.35, 0.8, stripe) * 0.85 + smoothstep(0.6, 0.95, rings) * 0.3 * step(0.32, mpos.y);
	ALBEDO = mix(light_col, dark_col, clamp(m, 0.0, 1.0));
	ROUGHNESS = 0.85;
}
