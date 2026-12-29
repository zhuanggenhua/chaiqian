shader_type spatial;

// The same paving scan as the city. Alpha tags individual finishes so the
// hedge, rails, applied letters and reflective stripe share an opaque batch.
uniform sampler2D scan : repeat_enable, filter_linear_mipmap;
varying vec3 site;
varying float inward;

void vertex() {
	site = VERTEX;
	inward = step(dot(NORMAL.xz, VERTEX.xz), -1.);
}

void fragment() {
	vec2 uv = vec2(site.x + site.z, site.y);
	vec3 grit = texture(scan, uv * .67).rgb;
	vec3 pigment = pow(COLOR.rgb, vec3(2.2));
	float finish = COLOR.a;
	float rough = .58;
	float light = 0.;
	float band = (uv.x - uv.y) * .78;
	float width = max(.015, fwidth(band));
	if (finish < .30) {
		// The street-facing side is artificial foliage; inside is pressed steel.
		vec3 steel = vec3(.45, .51, .53) * (.81 + .28 * grit.g);
		pigment = mix(pigment * (.38 + 1.28 * grit.g + .42 * grit.b), steel, inward);
		rough = .95 - .33 * inward;
	} else if (finish < .50) {
		float stripe = smoothstep(.25 - width, .25 + width, abs(fract(band) - .5));
		pigment = mix(pigment, vec3(.94, .51, .012), stripe);
	} else if (finish < .78) {
		light = .83;
	} else if (finish < .94) {
		light = .10;
	}
	ALBEDO = pigment * (.80 + .39 * grit.r);
	EMISSION = pigment * light;
	ROUGHNESS = rough;
}
