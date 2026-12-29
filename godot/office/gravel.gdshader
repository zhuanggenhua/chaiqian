shader_type spatial;
render_mode cull_disabled;
uniform sampler2D scan: repeat_enable, filter_linear_mipmap;
void fragment(){
	vec3 field=texture(scan,UV).rgb;
	ALBEDO=COLOR.rgb*vec3(.44,.409,.38)*(.16+.93*field.r+.18*field.g);
	ROUGHNESS=.92;
}
