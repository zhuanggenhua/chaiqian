shader_type spatial;
render_mode cull_disabled;

uniform sampler2D turbulence : repeat_enable, filter_linear_mipmap;
varying vec2 sample_uv;
varying vec4 chip;

void vertex() {
	chip = INSTANCE_CUSTOM;
	if (chip.z > .5 && chip.z < 1.5) {
		// A long tapered spine and a chipped edge on the window splinter.
		VERTEX.z *= .81 - .88 * VERTEX.x;
		VERTEX.x += .32 * VERTEX.z;
	}
	sample_uv = vec2(VERTEX.x + VERTEX.z * 0.47, VERTEX.y - VERTEX.z * 0.63)
		+ vec2(chip.x, chip.x * 5.0);
}

void fragment() {
	vec4 aggregate = texture(turbulence, sample_uv);
	vec3 mortar = mix(vec3(0.125, 0.102, 0.084), vec3(0.53, 0.49, 0.431), chip.y);
	ALBEDO = mortar * (0.36 + 0.83 * aggregate.r + 0.48 * aggregate.a);
	ROUGHNESS = .91;
	METALLIC = .0;
	if (chip.z > 1.5) {
		ALBEDO = mix(vec3(.035,.041,.055),vec3(.23,.225,.191),aggregate.a);
		ROUGHNESS = .36;
		METALLIC = .84;
	} else if (chip.z > .5) {
		float edge = pow(1.-clamp(abs(dot(NORMAL,VIEW)),.0,1.),3.);
		ALBEDO = mix(vec3(.014,.068,.085),vec3(.36,.78,.82),edge);
		ROUGHNESS = .1;
		METALLIC = .52;
	}
	EMISSION = vec3(7.0, 2.2, 0.21) * chip.w * chip.w;
}

void light() {
	float lambert = clamp(dot(NORMAL,LIGHT),.0,1.);
	DIFFUSE_LIGHT += LIGHT_COLOR * ATTENUATION * (lambert/PI);
	if (chip.z > .5) {
		// Broad enough to survive the distant construction camera. This
		// reflection tracks the shard orientation and the actual sun.
		float glint = max(0.,dot(NORMAL,normalize(VIEW+LIGHT)));
		SPECULAR_LIGHT += ATTENUATION*LIGHT_COLOR*pow(glint,48.)*
			(chip.z < 1.5 ? vec3(1.2,1.68,1.91) : vec3(.52));
	}
}
