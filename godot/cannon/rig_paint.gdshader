shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
uniform sampler2D wear : filter_linear_mipmap, repeat_enable;
varying vec2 grain;
varying vec3 local;

void vertex() {
	local = VERTEX;
	grain = (VERTEX.xy + VERTEX.z * vec2(.77, -.62)) * .81;
}

void fragment() {
	// Alpha identifies warning tape, exposed metal, paint, rubber and lenses.
	vec3 steel = texture(wear, grain).rgb;
	float alloy = step(.01, COLOR.a) - step(.47, COLOR.a);
	float rubber = step(.70, COLOR.a) * (1.0 - step(.94, COLOR.a));
	float lens = step(.94, COLOR.a);
	vec3 enamel = pow(COLOR.rgb, vec3(2.2));
	if (COLOR.a < .01) {
		float stripe = sin(atan(local.y, local.x)*14.0 - local.z * 12.0);
		float aa = max(.035, fwidth(stripe));
		enamel = mix(enamel, vec3(1., .61, .015), smoothstep(-aa, aa, stripe));
	}
	ALBEDO = enamel * (.63 + .56 * steel.r);
	METALLIC = .15 + alloy * .61 - rubber * .15;
	ROUGHNESS = .28 + steel.g * .25 + .38 * rubber - .10 * alloy;
	EMISSION = enamel * (lens * 2.0);
}
