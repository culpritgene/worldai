shader_type spatial;
// Colours the ground by the same rules as GolfCourse.surface(), so the edge you
// see is the edge the ball feels.
const int MAX_PAINTS = 64;
const int MAX_HOLES = 9;
const int LINE = 4;
uniform vec4 paints[MAX_PAINTS]; // along, right, radius, surface index
uniform float paint_toward[MAX_PAINTS]; // radians, for belts
uniform int paint_count = 0;
uniform int hole_count = 0;
uniform vec2 fairways[36];       // LINE points per hole
uniform vec4 greens[MAX_HOLES];  // along, right, radius, fairway half width
uniform vec2 tees[MAX_HOLES];
uniform vec3 areas[MAX_HOLES];   // a circle around each hole, to skip those far away
uniform float tee_radius = 3.5;
varying vec3 world;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}
vec3 colour(int s, vec2 p, float stripe, float fine, out float rough) {
	rough = 0.95;
	float blades = mix(1.0, 0.86 + 0.28 * noise(p * 28.0), fine);
	if (s == 1) return mix(vec3(0.20, 0.45, 0.15), vec3(0.245, 0.51, 0.18), step(0.5, fract(stripe / 10.0))) * blades;
	if (s == 2) return mix(vec3(0.29, 0.61, 0.27), vec3(0.32, 0.66, 0.30), step(0.5, fract(stripe / 3.0)));
	if (s == 3) return vec3(0.87, 0.78, 0.55) * (0.92 + 0.12 * noise(p * 6.0));
	if (s == 4) return vec3(0.10, 0.20, 0.22);
	if (s == 5) { rough = 0.12; return vec3(0.72, 0.88, 0.96) * (0.9 + 0.12 * noise(p * 0.8)); }
	if (s == 6) { rough = 0.5; return mix(vec3(0.80, 0.22, 0.42), vec3(0.92, 0.34, 0.52), step(0.5, fract((p.x + p.y) / 2.0))); }
	if (s == 7) return vec3(0.27, 0.55, 0.23) * blades;
	if (s == 8) { rough = 0.35; return vec3(0.36, 0.25, 0.16) * (0.75 + 0.45 * noise(p * 1.7)); }
	if (s == 9) return vec3(0.60, 0.58, 0.55) * (0.62 + 0.62 * hash(floor(p * 7.0)));
	if (s == 10) return vec3(0.25, 0.07, 0.03);
	if (s == 12) return vec3(0.16, 0.33, 0.11) * (0.62 + 0.62 * noise(p * 5.0)) * mix(1.0, 0.7 + 0.5 * noise(p * 20.0), fine);
	return vec3(0.23, 0.43, 0.17) * (0.82 + 0.28 * noise(p * 0.25) + 0.12 * noise(p * 2.0)) * mix(1.0, 0.80 + 0.36 * noise(p * 16.0), fine);
}
void vertex() { world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 p = vec2(-world.z, world.x);
	int s = 0;
	int top = -1;
	float stripe = p.x;
	for (int h = 0; h < hole_count; h++) {
		if (distance(p, areas[h].xy) > areas[h].z) continue;
		if (distance(p, greens[h].xy) <= greens[h].z) { s = 2; stripe = p.x; break; }
		if (distance(p, tees[h]) <= tee_radius) { s = 7; break; }
		for (int i = 0; i + 1 < LINE; i++) {
			vec2 a = fairways[h * LINE + i];
			vec2 d = fairways[h * LINE + i + 1] - a;
			float t = clamp(dot(p - a, d) / max(dot(d, d), 0.001), 0.0, 1.0);
			if (s == 0 && distance(p, a + d * t) <= greens[h].w) {
				s = 1;
				stripe = dot(p - tees[h], normalize(greens[h].xy - tees[h]));
			}
		}
	}
	for (int i = 0; i < paint_count; i++)
		if (distance(p, paints[i].xy) <= paints[i].z) { s = int(paints[i].w + 0.5); top = i; }
	float r;
	float fine = clamp(1.0 - length(VERTEX) / 35.0, 0.0, 1.0);
	vec3 seen = colour(s, p, stripe, fine, r);
	if (s == 11) { // a belt with arrows running the way it pushes
		vec2 q = p - paints[top].xy;
		float a = -paint_toward[top];
		q = vec2(cos(a) * q.x - sin(a) * q.y, sin(a) * q.x + cos(a) * q.y);
		float arrow = step(0.55, fract((q.x + abs(q.y)) / 2.0 - TIME * 1.5)) * step(abs(q.y), paints[top].z * 0.7);
		seen = mix(vec3(0.13, 0.16, 0.24), vec3(0.25, 0.85, 0.95), arrow);
		EMISSION = seen * arrow * 0.35;
		r = 0.5;
	}
	ALBEDO = pow(seen, vec3(1.7)); // colours above are as seen on screen
	ROUGHNESS = r;
	SPECULAR = 0.15;
}
