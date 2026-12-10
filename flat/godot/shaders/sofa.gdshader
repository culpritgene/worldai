// Striped sofa cover (red / navy / grey on cream) with the cat-painting tapestry over one end.
shader_type spatial;
uniform vec3 sofa_origin;
uniform vec3 sofa_axis = vec3(1.0, 0.0, 0.0);   // along the sofa's length
uniform vec3 sofa_front = vec3(0.0, 0.0, 1.0);  // direction the seat faces
uniform float tapestry_from = 0.1;
uniform int style = 0;                         // 0 = long sofa (cream stripes + tapestry), 1 = short sofa (grey blanket, orange stripes)              // metres along the axis where the tapestry starts
varying vec3 wpos;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }

void fragment() {
	vec3 d = wpos - sofa_origin;
	float t = dot(d, sofa_axis);
	float s = d.y - dot(d, sofa_front);
	vec3 c;
	if (style == 1) {
		float b = fract(s / 0.5) * 20.0;
		c = vec3(0.3, 0.3, 0.32);
		if (b < 0.5 || (b > 1.0 && b < 1.4) || (b > 1.9 && b < 2.2)) c = vec3(0.93, 0.62, 0.2);
		if (t > 0.45) {                               // the red-orange striped throw over the end by the fridge
			float k = fract(t / 0.16) * 4.0;
			c = k < 1.0 ? vec3(0.8, 0.2, 0.12) : (k < 2.0 ? vec3(0.95, 0.5, 0.1) : (k < 3.0 ? vec3(0.35, 0.33, 0.33) : vec3(0.93, 0.7, 0.2)));
		}
	} else if (t > tapestry_from) {
		vec2 cell = floor(vec2(t, s) / 0.17);
		float h = hash(cell);
		vec3 pal[5] = {vec3(0.85, 0.55, 0.15), vec3(0.15, 0.35, 0.7), vec3(0.75, 0.25, 0.2), vec3(0.2, 0.55, 0.65), vec3(0.9, 0.8, 0.4)};
		c = pal[int(h * 5.0) % 5];
		vec2 f = fract(vec2(t, s) / 0.17);
		float swirl = sin(f.x * 18.0 + sin(f.y * 12.0 + h * 6.0) * 2.0) * 0.5 + 0.5;
		c = mix(c, pal[int(h * 13.0) % 5], swirl * 0.5);
		c *= 1.0 - 0.6 * max(step(0.95, f.x), step(0.95, f.y));
	} else {
		float b = fract(s / 0.24) * 12.0;
		c = vec3(0.86, 0.83, 0.78);
		if (b < 1.6) c = vec3(0.55, 0.12, 0.16);
		else if (b > 3.0 && b < 3.8) c = vec3(0.55, 0.55, 0.55);
		else if (b > 6.0 && b < 7.2) c = vec3(0.12, 0.17, 0.3);
		else if (b > 9.0 && b < 9.8) c = vec3(0.55, 0.12, 0.16);
	}
	ALBEDO = c;
	ROUGHNESS = 0.95;
}
