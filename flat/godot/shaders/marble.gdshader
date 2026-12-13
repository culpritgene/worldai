// White marble wall tiles with grey veins and thin grout lines (second bathroom).
shader_type spatial;
varying vec3 wpos;
varying vec3 wnrm;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
float fbm(vec2 p) {
	float v = 0.0, a = 0.5;
	for (int i = 0; i < 4; i++) { v += a * noise(p); p *= 2.1; a *= 0.5; }
	return v;
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	// horizontal coordinate along the wall, vertical = height
	vec2 uv = abs(wnrm.x) > abs(wnrm.z) ? vec2(wpos.z, wpos.y) : vec2(wpos.x, wpos.y);
	float warp = fbm(uv * 1.3 + 7.0);
	float vein = abs(sin((uv.x * 1.4 + uv.y * 2.3 + warp * 5.0) * 2.2));
	float v = smoothstep(0.1, 0.0, vein) * smoothstep(0.3, 0.55, fbm(uv * 0.9));
	vec3 c = mix(vec3(0.8, 0.8, 0.81), vec3(0.4, 0.41, 0.45), v * 0.85);
	c -= 0.06 * fbm(uv * 3.0);
	vec2 t = fract(uv / vec2(0.6, 1.2));
	float grout = max(step(t.x, 0.006), step(t.y, 0.004));
	c = mix(c, vec3(0.55, 0.55, 0.57), grout);
	ALBEDO = c;
	ROUGHNESS = 0.18;
}
