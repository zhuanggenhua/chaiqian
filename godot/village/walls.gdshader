shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D stone_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D metal_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D signs_tex : filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool frame_only = false;
uniform bool patch = false;
uniform bool section = false;
uniform int palette = 0;
instance uniform vec4 patch_id = vec4(0.);
instance uniform vec4 breach = vec4(0.);
instance uniform vec3 part_size = vec3(1.);
varying flat vec4 code;
varying vec3 pos;
varying vec3 face;
varying flat vec2 metres;

void vertex() {
	code = patch ? patch_id : INSTANCE_CUSTOM;
	pos = VERTEX;
	face = NORMAL;
	// Each surface needs its own pair of dimensions. A slab can be
	// several metres deep with only centimetres of vertical thickness.
	vec3 dims=patch ? part_size : vec3(length(MODEL_MATRIX[0].xyz),length(MODEL_MATRIX[1].xyz),length(MODEL_MATRIX[2].xyz));
	metres=abs(NORMAL.y)>.5 ? dims.xz : (abs(NORMAL.x)>.5 ? dims.zy : dims.xy);
	if (!patch) {
		if (abs(NORMAL.x) > .5) UV = vec2(-sign(NORMAL.x)*pos.z,-pos.y)+.5;
		else if (abs(NORMAL.y) > .5) UV = vec2(pos.x,sign(NORMAL.y)*pos.z)+.5;
		else UV = vec2(sign(NORMAL.z)*pos.x,-pos.y)+.5;
	}
}

float line(float d, float w, float px) {
	return 1.-smoothstep(max(0., w-px*.54), w+px*.54, abs(d));
}

float stroke(vec2 p, vec2 a, vec2 b) {
	vec2 axis = b-a;
	return length((p-a)-axis*clamp(dot(p-a,axis)/dot(axis,axis),0.,1.));
}

// Worn brush mark on the removable steel placard, sampled by the intact
// box and by each surviving voxel patch in the same undistorted UVs.
float character(vec2 p, float px) {
	p+=vec2((p.y-.5)*.047,0.);
	float d=stroke(p,vec2(.205,.398),vec2(.412,.371));
	d=min(d,stroke(p,vec2(.329,.235),vec2(.320,.731)));
	d=min(d,stroke(p,vec2(.320,.731),vec2(.251,.702)));
	d=min(d,stroke(p,vec2(.198,.591),vec2(.406,.486)));
	d=min(d,stroke(p,vec2(.479,.335),vec2(.732,.245)));
	d=min(d,stroke(p,vec2(.484,.324),vec2(.465,.577)));
	d=min(d,stroke(p,vec2(.465,.577),vec2(.397,.725)));
	d=min(d,stroke(p,vec2(.474,.457),vec2(.794,.419)));
	d=min(d,stroke(p,vec2(.656,.448),vec2(.649,.774)));
	d=min(d,stroke(p,vec2(.552,.55),vec2(.778,.673)));
	float circle=abs(length(p-.5)-.429);
	return max(line(d,.026,px),line(circle,.015,px));
}

// Work in rest metres. The red core must be continuous through both the
// exposed wall thickness and the stripped render around an old opening.
vec3 brick_core(vec3 p, float seed, float dirt) {
	float course=floor(p.y/.105);
	float along=p.x+p.z*.99+mod(course,2.)*.1275;
	vec2 b=vec2(along,p.y)/vec2(.255,.105);
	float variation=fract(dot(floor(b),vec2(.3837,.2748))+seed);
	vec2 distance_to_joint=abs(fract(b+.5)-.5)*vec2(.255,.105);
	float seam=min(distance_to_joint.x,distance_to_joint.y);
	float aa=clamp(fwidth(seam),.001,.028);
	vec3 clay=mix(vec3(.133,.036,.016),vec3(.318,.104,.051),variation);
	float joint=1.-smoothstep(.001,.006+aa*.55,seam);
	return mix(clay,vec3(.23,.176,.139),joint)*(.38+1.06*dirt);
}

void fragment() {
	int kind = int(floor(code.x+.001));
	int id = int(round(fract(code.x)*32.));
	float key=fract(code.y);
	vec2 uv=clamp(UV,vec2(0.),vec2(1.));
	vec2 size=max(metres,vec2(.002));
	vec2 m=uv*size;
	vec2 dd=max(fwidth(m), vec2(.0001));
	vec2 edge=min(uv,1.-uv)*size;
	float ox=min(edge.x,edge.y);
	float ao=.80+.20*smoothstep(.001,.05,ox);
	vec2 swatch=m+vec2(key,key*.52);
	vec3 grain=texture(stone_tex,swatch*vec2(.51,.24)).rgb;
	float weather=texture(stone_tex,swatch*vec2(.64,.052)).g;
	float fade=.47+.62*grain.g+.35*weather;
	vec3 col=vec3(.48,.471,.436);
	float rough=.84, metal=0.,shine=.34;
	if (section) {
		vec2 q=pos.xy+pos.z*vec2(.73,-.69)+key;
		float f=texture(stone_tex,q*1.65).r;
		float grit=texture(stone_tex,q*6.32).g;
		if (UV2.y>1.5) {
			float wear=texture(metal_tex,q*2.2).g;
			col=mix(vec3(.026,.022,.021),vec3(.2,.061,.021),smoothstep(.31,.85,wear*grit*1.6));
			rough=.43+.28*f;
			metal=.56;
		} else if (UV2.y>.5) {
			vec3 pt=pos+.5*part_size;
			float cover=min(min(pt.x,part_size.x-pt.x),min(pt.z,part_size.z-pt.z));
			vec3 plaster=vec3(.5,.458,.39)*(.5+.9*grit);
			col=mix(plaster,brick_core(pt,key,grit),smoothstep(.008,.031,cover+.019*(f-.5)));
			rough=.96;
		} else if (kind==1) {
			vec3 cement=mix(vec3(.106,.093,.077),vec3(.274,.259,.227),f);
			col=mix(cement,vec3(.47,.452,.411),smoothstep(.54,.76,grit)*f);
			col*=.36+.8*grit+.54*f;
			rough=.96;
		} else {
			col=(kind==2 ? vec3(.17,.37,.39) : vec3(.344,.323,.3))*(.34+1.1*f);
			rough=kind==2?.18:.85;
			metal=kind==3?.58:0.;
		}
	} else if (kind==2) {
		vec3 glass=mix(vec3(.014,.029,.038),vec3(.072,.132,.134),key);
		float shade=1.-smoothstep(.02,.21,uv.y);
		float curtain=(1.-smoothstep(.15,.19,uv.x))+.6*smoothstep(.67,.7,uv.x);
		float pleats=.8+.15*sin(m.x*32.);
		col=mix(glass*(.55+.37*weather),vec3(.211,.178,.139)*pleats,curtain*step(.51,key));
		col*=.54+.24*shade+.26*ao;
		float frame=max(line(ox,.054,dd.x),line(m.x-size.x*.5,.019,dd.x));
		frame=max(frame,line(m.y-size.y*.258,.016,dd.y));
		if (id==10) {
			float bar=abs(fract(m.x/.124)-.5)*.124;
			float steel=line(bar,.008,dd.x)*(1.-smoothstep(.042,.103,dd.x));
			float rail=line(fract(m.y/.468)-.5,.021,dd.y/.468);
			col=mix(col,vec3(.26,.237,.208),max(steel,rail)*.85);
		}
		col=mix(col,vec3(.31,.283,.24)*fade,frame);
		rough=.17+.17*frame;
		shine=.62;
		metal=.13;
	} else if (kind==3) {
		float wear=texture(metal_tex,swatch*.63).g;
		col=mix(vec3(.053,.061,.069),vec3(.15,.146,.144),wear);
		rough=.43+.3*wear;
		metal=.35;
		if (id==6) { col=vec3(.332,.316,.295)*fade; metal=.09; }
		if (id==13) col=mix(vec3(.11,.06,.032),vec3(.26,.091,.047),wear);
		if ((id==7 || id==18) && abs(face.z)>.5) {
			vec2 tile=vec2(mod(floor(key*16.),2.),floor(key*8.));
			vec2 label=uv;
			if(id==18) label=vec2((floor(uv.y*4.)+uv.x)*.25,fract(uv.y*4.));
			float ink=texture(signs_tex,(tile+clamp(label,.012,.988))/vec2(2.,8.)).r;
			vec3 base=key<.5 ? vec3(.02,.117,.142) : vec3(.4,.046,.024);
			col=mix(base,vec3(.94,.879,.639),ink)*(.84+.22*wear);
			metal=.09;
		}
		if(id==8 || id==14 || id==17) {
			float slat=(id==8 ? m.y : m.x);
			float pitch=id==8 ? .081 : .158;
			float ripple=cos(slat*6.283185/pitch)*(1.-smoothstep(.028,.105,fwidth(slat)));
			col=id==8 ? vec3(.273,.273,.24) : (id==17 ? vec3(.02,.136,.392) : (key<.4 ? vec3(.066,.139,.178) : vec3(.336,.355,.375)));
			col*=(.9+.25*ripple)*fade;
		}
		if (id==9) {
			vec2 q=uv+.012*(grain.xy-.5);
			float ink=character(q,max(fwidth(q.x),fwidth(q.y))+.003)*smoothstep(.107,.325,grain.r);
			col=mix(vec3(.53,.012,.004),vec3(1.,.733,.255),ink)*(.74+.43*wear);
			metal=.0;
			rough=.74;
		}
		if (id==15 && abs(face.z)>.5) {
			vec2 q=(uv-vec2(.388,.5))*vec2(1.38,1.);
			float disk=length(q);
			float fin=cos(disk*157.)*(1.-smoothstep(.017,.048,fwidth(disk)));
			col=mix(vec3(.065+.047*fin),vec3(.43,.423,.36),smoothstep(.365,.412,disk))*fade;
			metal=.13;
		}
		if (id==15 && abs(face.z)<.5) {
			col=vec3(.382,.375,.326)*fade;
			if (abs(face.x)>.5) col*=.78+.14*cos(m.y*89.);
		}
		if (id==16) col=vec3(.205,.204,.162)*fade;
		if (id==13 && abs(face.y)>.5) {
			float seam=line(fract(m.x/.847)-.5,.018,dd.x/.847);
			col=mix(vec3(.113,.059,.029),vec3(.335,.115,.037),wear*grain.r*2.2);
			col=mix(col,vec3(.237,.223,.19),smoothstep(.33,.64,.3*weather+.7*grain.r));
			col*=(.67+.57*grain.g)*(1.-seam*.55);
		}
		col*=ao;
	} else {
		vec3 tile=vec3(.54,.522,.495);
		if (palette==1) tile=vec3(.466,.285,.254);
		if (palette==2) tile=vec3(.426,.455,.462);
		if (palette==3) tile=vec3(.443,.371,.305);
		if (palette==4) tile=vec3(.444,.428,.368);
		if (id==1) tile=palette==0 ? vec3(.235,.051,.041) : tile*.672;
		if (id==2) tile=vec3(.203,.182,.154);
		if (id==5 || id==12 || id==31) tile=vec3(.265,.244,.201);
		if (id==30) tile=vec3(.303,.278,.245);
		if (id==0 || id==1) {
			vec2 pitch=palette==1 ? vec2(.19,.085) : vec2(.092,.205);
			vec2 dist=abs(fract(m/pitch+.5)-.5)*pitch;
			vec2 seam=(1.-smoothstep(vec2(.001),.58*dd+.007,dist))*(1.-smoothstep(.19*pitch,.94*pitch,dd));
			float salt=fract(dot(floor(m/pitch),vec2(.4793,.8384)));
			float chips=(1.-smoothstep(.067,.293,grain.r))*step(.74,salt);
			tile*=(.939+.125*salt)*(1.-.36*max(seam.x,seam.y))*(1.-.65*chips);
			rough=.63+.18*grain.r;
		}
		float runoff=(1.-smoothstep(.18,.53,weather))*(1.-smoothstep(.0,1.82,m.y));
		col=tile*fade*ao*(1.-.416*runoff);
		if (abs(face.y)>.5) {
			float grit=texture(stone_tex,m*vec2(1.12,.89)+key).g;
			col=tile*(.27+.52*grain.g+.72*grit)*ao;
		}
	}
	if (patch && !section) {
		vec3 d=pos-breach.xyz;
		float edge_dist=length(d)-breach.w+.38*(grain.g-.49);
		float crushed=1.-smoothstep(.05,.59,edge_dist);
		float cracks=abs(fract(atan(d.y,d.x+.68*d.z+.00001)*2.069+.24*grain.g)-.5);
		col*=1.-crushed*(.48+.51*line(cracks,.026,.023));
		if (kind==1 && UV2.y>.5) {
			float tear=UV2.x+.34*crushed+.88*(grain.g-.5);
			vec3 clay=brick_core(pos+.5*part_size,key,texture(stone_tex,m*3.5).r);
			col=mix(col,vec3(.36,.314,.261)*fade,smoothstep(.27,.4,tear));
			col=mix(col,clay,smoothstep(.42,.54,tear));
		} else if (kind==1 && (id==30 || id==31)) {
			col*=1.-.48*UV2.x;
		}
		if (kind==2) col+=vec3(.32,.42,.44)*crushed*line(cracks,.028,.026);
	}
	if (code.y>=1. && !section)
		col=mix(col,vec3(.183,.16,.134),.22+.42*grain.r);
	if(frame_only && !section) {
		if (id!=30 && id!=31) discard;
		col=id==30 ? vec3(.93,.41,.04) : vec3(.135,.215,.245);
		EMISSION=col*.14;
	}
	ALBEDO=col;
	ROUGHNESS=rough;
	METALLIC=metal;
	SPECULAR=shine;
}
