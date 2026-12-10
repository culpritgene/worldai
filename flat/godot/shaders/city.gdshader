// Night view from the balcony: sky gradient, hills, and city lights.
shader_type spatial;
render_mode unshaded;
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
void fragment() {
	vec2 uv = vec2(UV.x, 1.0 - UV.y);
	vec3 sky = mix(vec3(0.06, 0.07, 0.14), vec3(0.01, 0.015, 0.04), uv.y);
	float hill = 0.32 + 0.08 * sin(uv.x * 7.0) + 0.04 * sin(uv.x * 23.0 + 1.0);
	float hill2 = 0.22 + 0.05 * sin(uv.x * 11.0 + 2.0);
	vec3 c = sky;
	if (uv.y < hill) {
		c = vec3(0.015, 0.018, 0.03);
		vec2 g = vec2(uv.x * 220.0, uv.y * 120.0);
		vec2 cell = floor(g);
		float h = hash(cell);
		float density = smoothstep(hill, hill2 - 0.1, uv.y);
		float lit = step(1.0 - 0.35 * density - 0.04, h);
		float d = length(fract(g) - 0.5);
		vec3 lamp = mix(vec3(1.0, 0.75, 0.4), vec3(0.9, 0.9, 1.0), hash(cell + 2.0));
		c += lamp * lit * smoothstep(0.35, 0.0, d) * 1.6;
	}
	float stars = step(0.9985, hash(floor(UV * 400.0))) * step(hill + 0.05, uv.y);
	ALBEDO = c + vec3(stars);
}
