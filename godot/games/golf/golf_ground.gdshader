shader_type spatial;
// Colours the ground by the same rules as GolfCourse.surface(), so the edge you
// see is the edge the ball feels.
const int MAX_PAINTS = 64;
const int MAX_LINE = 8;
uniform vec4 paints[MAX_PAINTS]; // along, right, radius, surface index
uniform int paint_count = 0;
uniform vec2 fairway[MAX_LINE];
uniform int fairway_count = 0;
uniform float fairway_half_width = 13.0;
uniform vec2 green_centre;
uniform float green_radius = 12.0;
uniform float tee_radius = 4.0;
varying vec3 world;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
float segment(vec2 p, vec2 a, vec2 b) {
	vec2 d = b - a;
	return distance(p, a + d * clamp(dot(p - a, d) / max(dot(d, d), 0.001), 0.0, 1.0));
}
vec3 colour(int s, vec2 p, out float rough) {
	rough = 0.95;
	float stripe = step(0.5, fract(p.x / 9.0));
	if (s == 1) return mix(vec3(0.17, 0.42, 0.13), vec3(0.21, 0.48, 0.16), stripe);
	if (s == 2) return mix(vec3(0.27, 0.60, 0.25), vec3(0.30, 0.65, 0.28), step(0.5, fract(p.x / 4.0)));
	if (s == 3) return vec3(0.83, 0.74, 0.50) * (0.92 + 0.12 * noise(p * 6.0));
	if (s == 4) return vec3(0.10, 0.20, 0.22);
	if (s == 5) { rough = 0.12; return vec3(0.72, 0.88, 0.96) * (0.9 + 0.12 * noise(p * 0.8)); }
	if (s == 6) { rough = 0.5; return mix(vec3(0.80, 0.22, 0.42), vec3(0.92, 0.34, 0.52), step(0.5, fract((p.x + p.y) / 2.0))); }
	if (s == 7) return vec3(0.24, 0.52, 0.20);
	return vec3(0.13, 0.35, 0.11) * (0.8 + 0.35 * noise(p * 0.7) + 0.2 * noise(p * 4.0));
}
void vertex() { world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 p = vec2(-world.z, world.x);
	int s = 0;
	for (int i = 0; i + 1 < fairway_count; i++)
		if (segment(p, fairway[i], fairway[i + 1]) <= fairway_half_width) s = 1;
	if (length(p) <= tee_radius) s = 7;
	if (distance(p, green_centre) <= green_radius) s = 2;
	for (int i = 0; i < paint_count; i++)
		if (distance(p, paints[i].xy) <= paints[i].z) s = int(paints[i].w + 0.5);
	float r;
	ALBEDO = pow(colour(s, p, r), vec3(1.7)); // colours above are as seen on screen
	ROUGHNESS = r;
	SPECULAR = 0.2;
}
