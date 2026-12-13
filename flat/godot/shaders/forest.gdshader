// The redwood-forest wallpaper from Denis's monitor, painted procedurally.
shader_type spatial;
render_mode unshaded;
float hash(float p) { return fract(sin(p * 127.1) * 43758.5453); }
void fragment() {
	vec2 uv = vec2(UV.x, 1.0 - UV.y);
	vec3 c = mix(vec3(0.25, 0.4, 0.2), vec3(0.75, 0.8, 0.6), uv.y);
	for (int i = 0; i < 9; i++) {
		float fi = float(i);
		float x = hash(fi + 1.0);
		float w = 0.03 + 0.07 * hash(fi + 7.0);
		float depth = hash(fi + 3.0);
		float trunk = smoothstep(w, w - 0.01, abs(uv.x - x));
		vec3 tc = mix(vec3(0.45, 0.2, 0.1), vec3(0.35, 0.3, 0.25), depth);
		c = mix(c, tc * (0.7 + 0.3 * sin(uv.x * 200.0)), trunk);
	}
	float ray = smoothstep(0.2, 0.0, abs(fract(uv.x * 2.0 - uv.y * 1.2) - 0.5)) * uv.y * 0.4;
	c += vec3(1.0, 0.95, 0.7) * ray;
	c = mix(c, vec3(0.2, 0.45, 0.15), smoothstep(0.25, 0.0, uv.y) * 0.8);
	ALBEDO = c;
}
