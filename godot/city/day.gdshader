shader_type sky;
render_mode use_half_res_pass;

// Baked, filtered lattice noise. Same six octaves and finite cloud deck as
// the South Street sky. The sky and reflected light use the same radiance.
uniform sampler2D field : repeat_enable, filter_linear_mipmap;
uniform vec3 daylight;

float noise_value(vec2 coord) {
	return texture(field, coord / 256.0).r;
}

float mass(vec2 p) {
	mat2 spin = mat2(vec2(1.91, 0.76), vec2(-0.76, 1.91));
	float v = 0.46 * noise_value(p);
	p = spin * p + 13.0;
	v += 0.25 * noise_value(p);
	p = spin * p + 11.0;
	v += 0.14 * noise_value(p);
	p = spin * p + 27.0;
	v += 0.085 * noise_value(p);
	p = spin * p;
	v += 0.043 * noise_value(p) + 0.022 * noise_value(spin * p);
	return v;
}

vec3 daylight_sky(vec3 d) {
	float up = max(0.0, d.y);
	float cosine = clamp(dot(d, daylight), 0.0, 1.0);
	vec3 sky_light = mix(vec3(0.805, 0.859, 0.904), vec3(0.045, 0.153, 0.365), 1.0 - exp(-6.7 * up));
	vec2 weather = d.xz * (5.3 / (up + 0.34)) + vec2(0.0, 23.18);
	float cover = mass(weather * 0.33 + vec2(12.2, 8.9));
	vec2 warp = vec2(noise_value(weather * 2.21), noise_value(weather * 2.21 + 21.0));
	vec2 p = weather + 0.18 * (warp - 0.5);
	float density = mass(p) * 0.79 + 0.21 * cover;
	float cloud = smoothstep(0.45, 0.64, density) * smoothstep(0.025, 0.23, up);
	float scatter = clamp(0.57 + 2.75 * (density - mass(p + daylight.xz * 0.36)), 0.0, 1.0);
	vec3 billow = mix(vec3(0.392, 0.463, 0.537), vec3(1.31, 1.29, 1.25), scatter);
	float silver = pow(cosine, 15.0) * (1.0 - smoothstep(0.481, 0.67, density));
	sky_light = mix(sky_light, billow + 0.59 * silver, cloud);
	sky_light += vec3(1.0, 0.917, 0.782) * (0.32 * pow(cosine, 7.0) + 0.67 * pow(cosine, 140.0)
		+ 5.2 * smoothstep(0.99983, 0.99997, cosine)) * (1.0 - 0.84 * cloud);
	return mix(vec3(0.158, 0.146, 0.133), sky_light, smoothstep(-0.22, 0.0, d.y));
}

void sky() {
	if (AT_HALF_RES_PASS || AT_CUBEMAP_PASS) {
		COLOR = daylight_sky(normalize(EYEDIR));
	} else {
		COLOR = HALF_RES_COLOR.rgb;
	}
}
