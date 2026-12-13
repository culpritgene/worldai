// Procedural floors: 0 = oak laminate planks, 1 = terrazzo, 2 = balcony tiles, 3 = large grey bathroom tiles. World-space, no UVs needed.
shader_type spatial;
uniform int kind = 0;
uniform vec3 base_color : source_color = vec3(0.74, 0.55, 0.34);
varying vec3 wpos;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }

void fragment() {
	vec2 p = wpos.xz;
	vec3 c;
	float rough = 0.5;
	if (kind == 0) {
		float pw = 0.19, pl = 1.3;
		float row = floor(p.x / pw);
		float off = hash(vec2(row, 1.7)) * pl;
		float col = floor((p.y + off) / pl);
		vec2 f = vec2(fract(p.x / pw), fract((p.y + off) / pl));
		float h = hash(vec2(row, col));
		float grain = sin(p.x * 90.0 + sin(p.y * 2.5 + h * 6.0) * 3.0 + h * 10.0) * 0.5 + 0.5;
		float knots = smoothstep(0.75, 1.0, sin(p.y * 7.0 + h * 20.0) * sin(p.x * 31.0 + h * 9.0));
		c = base_color * (0.86 + 0.22 * h) * (0.92 + 0.08 * grain) * (1.0 - 0.15 * knots);
		float edge = max(step(0.982, f.x), step(0.996, f.y));
		c *= 1.0 - 0.3 * edge;
		rough = 0.42;
	} else if (kind == 1) {
		vec2 g = p * 26.0;
		vec2 cell = floor(g);
		float h = hash(cell);
		float d = length(fract(g) - vec2(hash(cell + 3.1), hash(cell + 7.7)));
		float chip = step(d, 0.18 + 0.2 * h) * step(0.55, h);
		vec3 chip_col = mix(vec3(0.25, 0.25, 0.27), vec3(0.55, 0.55, 0.58), hash(cell + 1.3));
		c = mix(vec3(0.82, 0.82, 0.83), chip_col, chip);
		vec2 tile = fract(p / 0.6);
		c *= 1.0 - 0.15 * max(step(0.99, tile.x), step(0.99, tile.y));
		rough = 0.35;
	} else if (kind == 3) {
		vec2 tile = fract(p / 0.6);
		float h = hash(floor(p / 0.6));
		c = vec3(0.78, 0.78, 0.77) * (0.95 + 0.06 * h);
		c *= 1.0 - 0.2 * max(step(0.99, tile.x), step(0.99, tile.y));
		rough = 0.3;
	} else {
		vec2 tile = fract(p / 0.4);
		float h = hash(floor(p / 0.4));
		float star = smoothstep(0.12, 0.1, abs(abs(tile.x - 0.5) + abs(tile.y - 0.5) - 0.3));
		c = mix(vec3(0.55, 0.5, 0.45), vec3(0.4, 0.37, 0.35), star) * (0.92 + 0.1 * h);
		c *= 1.0 - 0.3 * max(step(0.98, tile.x), step(0.98, tile.y));
		rough = 0.7;
	}
	ALBEDO = c;
	ROUGHNESS = rough;
}
