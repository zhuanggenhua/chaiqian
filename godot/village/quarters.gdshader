shader_type spatial;
render_mode cull_back, diffuse_burley;

// Local colours and surface type accompany every piece in the single batch.
// The soft lift represents light bounced through the missing windows.
uniform sampler2D grain : repeat_enable, filter_linear_mipmap;
varying flat vec4 finish;
varying vec3 axis;

void vertex() {
	finish = INSTANCE_CUSTOM;
	axis = NORMAL;
	if (abs(NORMAL.x)>.5) UV=vec2(-sign(NORMAL.x)*VERTEX.z,-VERTEX.y)+.5;
	else if (abs(NORMAL.y)>.5) UV=vec2(VERTEX.x,sign(NORMAL.y)*VERTEX.z)+.5;
	else UV=vec2(sign(NORMAL.z)*VERTEX.x,-VERTEX.y)+.5;
}

float disc(vec2 p,float r,float aa) {
	return 1.-smoothstep(r-aa,r+aa,length(p));
}

float bar(float x,float halfwidth,float aa) {
	return 1.-smoothstep(max(0.,halfwidth-aa),halfwidth+aa,abs(x));
}

// A faded child's crayon seascape left taped in the room. Original shapes
// drawn in local coordinates, without external artwork or text textures.
vec3 drawing(vec2 p,float aa) {
	vec3 sky=vec3(.35,.68,.77);
	sky=mix(sky,vec3(.98,.68,.095),disc(p-vec2(.74,.24),.154,aa));
	float hill=.56+.105*sin(9.*p.x);
	sky=mix(sky,vec3(.12,.35,.13),smoothstep(hill-aa,hill+aa,p.y));
	sky=mix(sky,vec3(.035,.225,.39),smoothstep(.68-aa,.68+aa,p.y));
	float sail=step(.31,p.x)*step(p.x,.514)*step(.37+.5*(.51-p.x),p.y)*step(p.y,.677);
	float sail2=step(.552,p.x)*step(p.x,.755)*step(.29+1.45*(p.x-.54),p.y)*step(p.y,.677);
	sky=mix(sky,vec3(.99,.81,.65),sail);
	sky=mix(sky,vec3(.84,.086,.035),sail2);
	float skiff=bar(p.y-.75,.057,.006)*step(abs(p.x-.528),.26-(p.y-.72)*.51);
	sky=mix(sky,vec3(.67,.195,.026),skiff);
	float rim=step(.043,min(min(p.x,p.y),min(1.-p.x,1.-p.y)));
	return mix(vec3(.87,.756,.521),sky,rim);
}

void fragment() {
	vec2 q=UV;
	int kind=int(finish.a+.5);
	float aa=clamp(max(fwidth(q.x),fwidth(q.y))*.47,.002,.117);
	vec3 weather=texture(grain,q*vec2(1.27,.328)).rgb;
	vec3 base=finish.rgb;
	float finish_roughness=.87;
	if(kind==1){
		// Rolled fabric edge and alternating sun-faded printed panels.
		float falloff=1.-smoothstep(.029,.101,aa);
		float folds=cos(q.x*36.+q.y*1.3+sin(q.y*4.));
		base*=.861+.23*falloff*folds;
		vec2 pattern=fract(q*vec2(5.,9.))-.5;
		float print=disc(pattern,.213,aa*4.)*falloff;
		base=mix(base,vec3(.88,.735,.472),.41*print);
		float seam=bar(q.y-.086,.019,aa)+bar(q.y-.961,.018,aa);
		base=mix(base,vec3(.76,.70,.59),seam*.41);
	} else if (kind==2) {
		float cut=texture(grain,q*vec2(1.12,.064)).r;
		base*=.57+.91*cut;
		finish_roughness=.66;
	} else if(kind==3){
		vec2 m=fract(q*vec2(13.,5.))-.5;
		float dot_pattern=disc(m,.183,aa*5.)*(1.-smoothstep(.023,.08,aa));
		base=mix(base,vec3(.79,.74,.61),.37*dot_pattern);
		float dirt=1.-smoothstep(.11,.357,weather.r);
		base=mix(base,vec3(.2,.124,.092),dirt*.53);
	} else if(kind==4 && axis.z>.5){
		base=drawing(q,aa);
	} else if(kind==5 && axis.z>.5){
		float topper=1.-smoothstep(.188-aa,.188+aa,q.y);
		float day=bar(fract(q.y*7.)-.5,.17,aa)*bar(fract(q.x*9.)-.5,.19,aa);
		float edge=step(abs(q.x-.5),.396)*step(.258,q.y)*step(q.y,.91);
		base=mix(base,vec3(.19,.13,.095),day*edge*.75);
		base=mix(base,vec3(.64,.042,.019),topper);
	} else if(kind==6) {
		float grid=bar(abs(q.x-.5)-.467,.014,aa)+bar(abs(q.y-.5)-.469,.017,aa);
		base*=1.-.24*grid;
	} else if(kind==7 && axis.z>.5){
		vec3 photo=vec3(.63,.666,.578);
		vec2 p=(q-.5)*vec2(1.29,1.);
		p.x+=.055*cos(p.y*9.8);
		float leaves=disc(p+vec2(.209,.155),.191,aa)+disc(p-vec2(.179,-.16),.198,aa)+disc(p+vec2(.007,-.01),.215,aa);
		photo=mix(photo,vec3(.032,.228,.092)*(.6+weather.g),clamp(leaves,0.,1.));
		photo=mix(photo,vec3(.22,.147,.049),bar(p.x,.121,aa)*bar(p.y-.269,.091,aa));
		base=mix(base,photo,step(.041,min(min(q.x,q.y),min(1.-q.x,1.-q.y))));
	}
	base*=.48+.41*weather.g;
	ALBEDO=base;
	EMISSION=base*.046;
	ROUGHNESS=finish_roughness;
}
