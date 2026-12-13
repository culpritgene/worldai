shader_type spatial;
render_mode unshaded;
uniform sampler2D reflection : source_color, filter_linear;
void fragment() {
	vec3 c = texture(reflection, vec2(1.0 - UV.x, UV.y)).rgb;
	ALBEDO = c * vec3(0.93, 0.96, 0.96);
}
