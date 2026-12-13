shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled;
void fragment() {
	float ripple = sin(UV.y * 60.0 - TIME * 25.0 + UV.x * 6.28) * 0.5 + 0.5;
	ALBEDO = mix(vec3(0.65, 0.8, 0.95), vec3(0.95, 0.98, 1.0), ripple * 0.6);
	ALPHA = 0.55 + 0.25 * ripple;
}
