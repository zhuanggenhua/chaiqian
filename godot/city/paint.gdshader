shader_type spatial;

// Reuse Traffic.bin's per-vertex roughness, metallic and paint mask.
void vertex() {
	if (COLOR.a > 0.5) {
		vec3 palette[6] = { vec3(0.031,0.24,0.16), vec3(0.52,0.54,0.55),
			vec3(0.02,0.05,0.09), vec3(0.43,0.045,0.024),
			vec3(0.26,0.29,0.33), vec3(0.033,0.035,0.043) };
		COLOR.rgb = palette[INSTANCE_ID % 6];
	}
}

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = UV.x;
	METALLIC = UV.y;
}
