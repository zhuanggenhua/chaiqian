shader_type spatial;
render_mode diffuse_burley;
uniform sampler2D scan : filter_linear_mipmap_anisotropic, repeat_enable;
varying vec2 ground;

void vertex() {
	ground = VERTEX.xz;
}

void fragment() {
	vec2 p = ground;
	vec2 a = abs(p);
	vec2 dd = max(fwidth(p),vec2(.0001));
	vec3 dust = texture(scan,p*.177+vec2(.39,.615)).rgb;
	vec3 soil = texture(scan,p*.069).rgb;
	vec3 grit = texture(scan,p*.848).rgb;
	// Uneven dirt margin exposes the original paving directly at the edge
	// of the parcel. The underlying hard surface still takes every bounce.
	float apron=min(12.-a.x,22.-a.y);
	if (apron<(.28+.41*grit.r+.95*soil.g)*(.18+1.17*dust.g)) discard;
	float age = .58*soil.g+.42*dust.b;
	vec2 irregular = abs(fract(p/vec2(3.6,4.8)+.5)-.5)*vec2(3.6,4.8);
	float slab = 1.-smoothstep(.002,.021+.45*max(dd.x,dd.y),min(irregular.x,irregular.y));
	float grit_color = .26+.69*grit.g+.71*dust.g;
	vec3 yard = vec3(.194,.185,.163)*grit_color*(1.-.34*slab);
	float loose = smoothstep(.32,.603,age+.158*grit.r);
	vec3 earth = mix(vec3(.089,.069,.054),vec3(.214,.17,.136),soil.b);
	yard = mix(yard,earth*(.263+.83*grit.r+.63*dust.b),loose*.875);
	// Earth scuffed by two passing undercarriages. The tread shifts with
	// each bend, then breaks into dry patches towards the road.
	for(int i=0;i<2;i++){
		float center = (i==0 ? -3.28+.34*p.y : 6.31-.441*p.y);
		float outside = abs(abs(p.x-center)-1.285);
		float rut = 1.-smoothstep(.249,.41,outside+.14*(dust.r-.5));
		float ridges = abs(fract(3.96*(p.y+outside*.39))-.5);
		float pad = 1.-smoothstep(.219,.276+dd.y,ridges);
		float worn = smoothstep(.16,.55,.5*dust.r+.5*soil.g);
		yard*=1.-rut*worn*(.096+.211*pad);
	}
	float kerb=max(smoothstep(9.15,12.25,a.x),1.-smoothstep(5.6,9.85,p.y));
	yard *= 1.-.34*kerb;
	yard*=1.-.08*smoothstep(.54,.71,soil.r+.09*grit.b);
	ALBEDO=yard;
	ROUGHNESS=.956-.19*age;
}
