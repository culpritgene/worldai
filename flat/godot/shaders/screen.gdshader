// Laptop screen: a code editor scrolling by.
shader_type spatial;
render_mode unshaded;
uniform float on = 1.0;
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
void fragment() {
	vec2 uv = UV;
	float line = floor(uv.y * 28.0 + TIME * 0.8);
	float indent = floor(hash(vec2(line, 1.0)) * 4.0) * 0.05;
	float len = 0.2 + hash(vec2(line, 2.0)) * 0.6;
	float in_line = step(0.05 + indent, uv.x) * step(uv.x, 0.05 + indent + len) * step(0.25, fract(uv.y * 28.0 + TIME * 0.8));
	float word = step(0.15, fract(uv.x * 14.0 + hash(vec2(line, 3.0))));
	vec3 col = mix(vec3(0.5, 0.8, 1.0), vec3(1.0, 0.7, 0.4), step(0.6, hash(vec2(line, 4.0))));
	vec3 c = vec3(0.08, 0.09, 0.12) + col * in_line * word * 0.9;
	ALBEDO = c * on;
}
