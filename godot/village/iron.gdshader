shader_type spatial;
uniform sampler2D wear : source_color, repeat_enable;
varying vec3 rest;
void vertex() {
	rest = (MODEL_MATRIX * vec4(VERTEX,1.)).xyz;
}
void fragment() {
	vec3 n = abs((INV_VIEW_MATRIX * vec4(NORMAL,0.)).xyz);
	vec2 p = n.y>.7 ? rest.xz : vec2(rest.x+rest.z,rest.y);
	float grain = texture(wear,p*.41).r;
	float oxide = texture(wear,p*vec2(.69,.16)).g;
	ALBEDO = mix(COLOR.rgb*COLOR.rgb*(.52+grain*.87),vec3(.162,.048,.017),smoothstep(.48,.85,oxide)*.86);
	ROUGHNESS = .57+grain*.32;
	METALLIC = .38;
}
