shader_type spatial;
render_mode cull_back, diffuse_burley;

uniform sampler2D scan : filter_linear_mipmap, repeat_enable;
varying vec2 metres;
varying vec2 span;
varying flat float seed;

void vertex() {
	vec3 size=vec3(length(MODEL_MATRIX[0].xyz),length(MODEL_MATRIX[1].xyz),length(MODEL_MATRIX[2].xyz));
	span = abs(NORMAL.y)>.5 ? size.xz : (abs(NORMAL.x)>.5 ? size.zy : size.xy);
	metres = UV*span;
	seed = fract(float(INSTANCE_ID)*.61803398);
}

void fragment() {
	vec2 p=metres+vec2(seed,seed*.7);
	vec3 grain=texture(scan,p*vec2(.57,.42)).rgb;
	float salt=texture(scan,p*3.77).g;
	float streak=texture(scan,p*vec2(.82,.064)).g;
	vec2 edge=min(metres,span-metres);
	float border=min(edge.x,edge.y);
	float chipped=1.-smoothstep(.001,.024,border+(.42-salt)*.019);
	vec3 base=pow(max(COLOR.rgb,vec3(0.)),vec3(2.22));
	float rough=.36+grain.g*.78+salt*.48;
	if (max(span.x,span.y)>1.1) {
		// Water-stained room plaster, ceiling bands and a painted dado.
		float h=mod(metres.y,3.24);
		float stripe=1.-smoothstep(2.10,2.17,h+grain.r*.055);
		float seam=smoothstep(.003,.032,abs(h-2.12));
		base=mix(base*vec3(.5,.76,.66),base*1.46,stripe)*(.68+seam*.32);
		rough*=.54+streak*.87;
	}
	ALBEDO=mix(base,base*.54+vec3(.074,.057,.042),chipped*.71)*rough;
	ROUGHNESS=.83+.17*salt;
	SPECULAR=.085;
}
