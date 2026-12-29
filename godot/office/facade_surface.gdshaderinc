uniform sampler2D stone_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D metal_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D signs_tex : filter_linear_mipmap_anisotropic, repeat_disable;
#ifdef DETACHED_SLAB
const bool patch = true;
#else
uniform bool patch = false;
#endif
uniform bool section = false;
uniform bool frame_only = false;
instance uniform vec4 patch_id = vec4(0.);
instance uniform vec4 breach = vec4(0.);
instance uniform int plate_row = -1;
#ifndef DETACHED_SLAB
// The load-bearing and visual surfaces use the same material-space
// displacement. A row is shared by every intact and cut piece of a bay.
uniform sampler2D plate_data : filter_nearest, repeat_disable;
vec3 plate_delta(int index, int row, vec4 probe) {
	return vec3(dot(texelFetch(plate_data,ivec2(index,row),0),probe),
		dot(texelFetch(plate_data,ivec2(index+1,row),0),probe),
		dot(texelFetch(plate_data,ivec2(index+2,row),0),probe));
}
#endif
varying vec3 pos;
varying vec3 member;
varying flat vec4 code;

void vertex(){
	pos = VERTEX;
	#ifdef DETACHED_SLAB
	code = patch_id;
	member = VERTEX;
	#else
	code = patch ? patch_id : INSTANCE_CUSTOM;
	// A slab's encoded height is its *thickness*. Using it as the
	// second texture axis stretches a 34 cm scan across the entire bay.
	// Intact instances and their replacements share material metres.
	member = patch ? VERTEX : VERTEX*vec3(length(MODEL_MATRIX[0].xyz),
		length(MODEL_MATRIX[1].xyz),length(MODEL_MATRIX[2].xyz));
	// BoxMesh uses a 3 x 2 atlas, whereas voxel.Surface.quad exports
	// [0, 1] per face. Use the same handedness before and after a cut.
	if (!patch) {
		if (abs(NORMAL.x) > .5) UV = vec2(-sign(NORMAL.x)*pos.z,-pos.y)+.5;
		else if (abs(NORMAL.y) > .5) UV = vec2(pos.x,sign(NORMAL.y)*pos.z)+.5;
		else UV = vec2(sign(NORMAL.z)*pos.x,-pos.y)+.5;
	}
	// The deck transform is rigid. Recover its three axes from the
	// scaled MultiMesh box or the unscaled voxel patch. Columns already
	// interpolate between storeys and must not be transformed twice.
	if (plate_row>=0 && round(fract(code.x)*32.)!=30.) {
		vec4 deck = texelFetch(plate_data,ivec2(0,plate_row),0);
		int lane = int(code.x*.25)-1;
		code.x -= float(lane+1)*4.;
		bool folded = lane>=0 && dot(abs(texelFetch(plate_data,ivec2(10+3*lane,plate_row),0).xyz),vec3(1.))>.5;
		vec4 rail = vec4(0.);
		if (lane>=0 && round(fract(code.x)*32.)!=31.) rail=texelFetch(plate_data,ivec2(22+lane,plate_row),0);
		if (deck.w>.5 || folded || dot(rail.xyz,rail.xyz)>0.) {
			vec3 scale = vec3(length(MODEL_MATRIX[0].xyz),length(MODEL_MATRIX[1].xyz),length(MODEL_MATRIX[2].xyz));
			if (min(min(scale.x,scale.y),scale.z)>.0001) {
				mat3 axes = mat3(MODEL_MATRIX[0].xyz/scale.x,MODEL_MATRIX[1].xyz/scale.y,MODEL_MATRIX[2].xyz/scale.z);
				vec3 source = transpose(axes)*(MODEL_MATRIX[3].xyz-deck.xyz)+VERTEX*scale;
				vec3 rest = source;
				if (folded) source = plate_delta(10+3*lane,plate_row,vec4(rest,1.));
				source += rail.xyz*(rail.w-rest.y);
				// Most facade vertices touch at most one blend strip.
				// Skip the other texture rows, even in the shadow passes.
				vec3 delta = source-rest;
				if (deck.w>.5 && textureSize(plate_data,0).x==51) {
					vec2 g=clamp(source.xz/vec2(6.5,5.25)+2.,vec2(0.),vec2(4.));
					ivec2 ij=min(ivec2(3),ivec2(g));
					vec2 w=g-vec2(ij);
					int i=26+ij.x+5*ij.y;
					vec3 a=mix(texelFetch(plate_data,ivec2(i,plate_row),0).xyz,texelFetch(plate_data,ivec2(i+1,plate_row),0).xyz,w.x);
					vec3 b=mix(texelFetch(plate_data,ivec2(i+5,plate_row),0).xyz,texelFetch(plate_data,ivec2(i+6,plate_row),0).xyz,w.x);
					delta+=mix(a,b,w.y);
				} else if (deck.w>.5) {
					vec2 w = 1.-smoothstep(vec2(0.),vec2(6.5,5.25),abs(source.xz));
					vec4 probe = vec4(source,1.);
					if (w.x>0.) delta += plate_delta(1,plate_row,probe)*(w.x*(1.-w.y));
					if (w.y>0.) delta += plate_delta(4,plate_row,probe)*(w.y*(1.-w.x));
					if (w.x*w.y>0.) delta += plate_delta(7,plate_row,probe)*(w.x*w.y);
				}
				VERTEX += delta/scale;
			}
		}
	}
	#endif
}

void fragment(){
	#ifndef DETACHED_SLAB
	// Reconstruct the actual bent triangle plane for light and glass.
	if (plate_row>=0) {
		vec3 n = cross(dFdx(VERTEX),dFdy(VERTEX));
		if (dot(n,n)>1.e-16) NORMAL = normalize(n)*sign(dot(NORMAL,n));
	}
	#endif
	float kind = floor(code.x + .001);
	float detail = round(fract(code.x)*32.);
	float key = fract(code.y);
	// Width and height retain their magnitudes. Their signs identify
	// the loaded mullion and a diagonal arriving from the frame.
	vec2 size = abs(code.zw);
	vec2 st = clamp(UV, vec2(0.), vec2(1.));
	vec2 metric = st * size;
	bool structural = detail>=30.;
	if (structural) metric = member.xz+member.y*vec2(.73,-.67)+key*4.56;
	vec2 pixel = max(fwidth(metric), vec2(.0001));
	vec2 edge = min(st,1.-st)*size;
	if (detail==31.) edge.y = min(st.y,1.-st.y)*size.x*.81;
	vec2 border = smoothstep(vec2(.008),pixel+.034,edge);
	float cavity = .70+.30*min(border.x,border.y);
	float variation = fract(key*67.53);
	vec3 light = vec3(0.);
	float metal = .0;
	float shine = .4;
	float rough = .84;
	vec3 col;
	bool trim = kind==3. && detail!=3.;
	if(section) {
		// Project in rest space so small voxel faces share the same grain.
		vec2 cut_uv = pos.xy+pos.z*vec2(.73,-.69)+key;
		if (UV2.y>1.5 && detail>=30.) {
			// voxel.gd emits these vertices only where a bar crosses
			// a fresh opening. Retain a dark core under worn oxide.
			float wear=texture(metal_tex,cut_uv*2.2).g;
			float rust=smoothstep(.36,.74,wear+.14*key);
			col=mix(vec3(.033,.03,.029),vec3(.34,.118,.038),rust);
			metal=mix(.76,.38,rust);
			rough=mix(.44,.81,rust);
		} else if (kind==2.) {
			float silver = pow(1.-clamp(dot(NORMAL,VIEW),0.,1.),2.);
			col=mix(vec3(.04,.16,.166),vec3(.45,.78,.82),silver);
			light=vec3(.061,.178,.19)*(.33+silver);
			rough=.12;
			shine=.87;
		} else if (trim) {
			float scrape=texture(metal_tex,cut_uv*vec2(1.4,3.9)).g;
			col=mix(vec3(.15,.146,.134),vec3(.65,.65,.63),scrape);
			rough=.22+.15*scrape;
			metal=.83;
		} else {
			vec3 scan = texture(stone_tex,cut_uv*.95).rgb;
			float chips = texture(stone_tex,cut_uv*3.8).g;
			float grain = chips*.82+scan.g*.18;
			float gravel = smoothstep(.43,.615,grain);
			float pores = 1.-smoothstep(.20,.33,grain);
			col = mix(vec3(.123,.119,.112),vec3(.56,.51,.431),gravel);
			col *= (.44+.76*scan.r+.26*scan.g)*(1.-.58*pores);
			rough = .97;
		}
	} else if (kind==2.){
		// Recessed rooms and sun blinds behind the reflective curtain wall.
		vec2 lens = vec2(dot(VIEW,dFdx(VERTEX)/max(.00001,length(dFdx(VERTEX)))),VIEW.y);
		vec2 room = st + clamp(lens*.115,vec2(-.25),vec2(.25));
		float shade = .11+.80*fract(9.33*key);
		float slats = .82+.18*cos(metric.y*76.)*(1.-smoothstep(.024,.085,pixel.y));
		float blind = (1.-smoothstep(shade-.012,shade+.013,room.y))*step(.65,variation);
		float ceiling = 1.-smoothstep(.0,.17,room.y);
		float strip = (1.-smoothstep(.011,.024+fwidth(room.y),abs(room.y-.141)))*step(abs(room.x-.49),.25);
		float post = 1.-smoothstep(.012,.03+fwidth(room.x),abs(room.x-.27-.46*key));
		float wall = smoothstep(.05,.28,room.x)*smoothstep(.05,.28,1.-room.x);
		vec3 inside = mix(vec3(.011,.021,.034),vec3(.055,.070,.074),key*wall);
		inside *= (1.-.6*post)*(.62+.33*ceiling+.24*wall);
		inside = mix(inside,vec3(.128,.151,.149)*slats,blind);
		float grime=texture(stone_tex,metric*vec2(.53,.08)+key).r;
		col = inside*(.54+.35*grime)*cavity;
		float lit=step(.79,key)*(1.-blind);
		light=vec3(.96,.741,.5)*(.027+strip*.91)*lit;
		rough=.119+.072*variation+.065*grime;
		shine=.61;
		metal=.09;
	} else {
		vec3 speckle = texture(stone_tex, metric*vec2(.41,.49)+vec2(key,0.)).rgb;
		float weather = texture(stone_tex,metric*vec2(.35,.055)+key).g;
		vec2 lines = abs(fract(metric/vec2(1.62,1.0867)+.5)-.5)*vec2(1.62,1.0867);
		vec2 grout = (1.-smoothstep(vec2(.003),pixel+.014,lines)) * (1.-smoothstep(vec2(.03),vec2(.19),pixel));
		vec3 stone = mix(vec3(.38,.36,.326),vec3(.57,.55,.486),variation);
		if(detail==11.) stone=vec3(.49,.477,.42);
		if(detail==3.) stone=vec3(.46,.457,.412)*(.88+.12*variation);
		if(detail==12.) stone=vec3(.152,.163,.17);
		col=stone*(.41+.63*speckle.r+.25*weather)*cavity*(1.-.25*max(grout.x,grout.y));
		if (structural) {
			// Preserve formwork across broad, undamaged bearing faces.
			// Crushed paste and exposed aggregate follow only the live
			// damaged edge, never the grout grid of the facade panels.
			float coarse=texture(stone_tex,metric*.87).r;
			col=stone*(.41+.54*speckle.r+.36*coarse)*cavity;
			if (code.y>=1. || patch) {
				float grain=texture(stone_tex,metric*3.65).g;
				float rim=patch ? UV2.x : 0.;
				float bite=1.-smoothstep(.02,.29,min(edge.x,edge.y)+.48*(coarse-.5)+.16*(grain-.5));
				float loss=max(rim,bite*smoothstep(.24,.63,coarse+speckle.g*.36));
				vec3 chip=mix(vec3(.081,.079,.073),vec3(.52,.487,.433),smoothstep(.29,.62,grain));
				col=mix(col,chip,loss*.86);
				// One irregular branch tapers into the remaining web.
				vec2 q=detail==31. ? member.xz : vec2(member.x+member.z,member.y);
				q.x*=key>.5 ? -1. : 1.;
				float fracture=q.y+(.38+.55*variation)*q.x-(key-.5)*1.7;
				fracture+=.28*(coarse-.46)+.061*(grain-.5)+.093*sin(q.x*5.1+key);
				float fork=fracture-.92*max(.0,q.x+.56)-.12*(speckle.g-.46);
				float gap=min(abs(fracture),abs(fork)+max(.0,-q.x-.56));
				float px=clamp(fwidth(fracture),.004,.14);
				float crack=1.-smoothstep(.004,.019+px*.51,gap);
				col*=1.-crack*.82*(1.-smoothstep(.42,2.62,q.x));
				rough=.95;
			}
		}
		if(trim){
			vec3 wear=texture(metal_tex,metric*.58).rgb;
			col=mix(vec3(.05,.074,.092),vec3(.141,.154,.158),wear.r)*cavity;
			metal=.56;
			rough=.29+.21*wear.g;
			if(detail==8.) col*=.36+.48*smoothstep(.1,.58,fract(metric.y*12.));
			if(detail==7.) {
				float id=floor(key*15.99);
				vec2 tile=vec2(mod(id,2.),floor(id*.5));
				float aspect=size.x/max(size.y,.01);
				vec2 label=(st-.5)*max(vec2(1.),vec2(aspect/4.8,4.8/aspect))+.5;
				float ink=texture(signs_tex,(tile+clamp(label,.01,.99))/vec2(2.,8.)).r;
				ink*=step(max(abs(label.x-.5),abs(label.y-.5)),.5);
				metal=.11;
				rough=.45;
				col=mix(key>.47?vec3(.025,.104,.09):vec3(.3,.05,.019),vec3(.956,.818,.63),ink);
				light=vec3(.24,.19,.14)*ink;
			}
		}
	}
	if(patch && !section){
		vec3 d=pos-breach.xyz;
		vec3 dirt=texture(stone_tex,(pos.xy+pos.z*vec2(.64,.77))*.47).rgb;
		float distance_edge=max(0.,length(d)-breach.w+.27*(dirt.g-.49));
		float soot=1.-smoothstep(.0,.48+dirt.b*.73,distance_edge);
		light*=1.-soot;
		vec2 a=vec2(d.x+d.z,d.y);
		float ring=length(a);
		// Cracks have consistent angular spacing across the atan seam.
		float phi=atan(a.y,a.x+.00001);
		float angular=phi*(1./6.2831853);
		float phase=angular*15.+key*5.+.14*sin(13.*phi+ring*2.3)+.25*(dirt.r-.5);
		float arc=fract(phase);
		float px=clamp(fwidth(ring),.004,.048);
		float seam=min(arc,1.-arc)*max(.4,ring)*.419;
		if(kind==2.){
			// A short web of curved splits branches from the longer rays.
			float web=abs(fract((ring-breach.w)*3.3+.62*arc+.31*sin(17.*phi)+dirt.r*.62)-.5);
			float strands=(1.-smoothstep(.001,.007+px,seam))*soot;
			strands+= (1.-smoothstep(.0,.033+2.5*px,web))*soot*soot*.51*smoothstep(.39,.65,dirt.g);
			col*=1.-.37*soot;
			col+=vec3(.28,.45,.50)*strands;
			light+=vec3(.06,.14,.16)*strands;
			rough=mix(rough,.35,soot);
		} else if (trim) {
			float edge_wear=(1.-smoothstep(.02,.16,distance_edge))*dirt.r;
			col=mix(col*vec3(.42,.34,.31),col,1.-soot);
			col+=vec3(.47,.46,.44)*edge_wear;
			rough=mix(rough,.31,edge_wear);
			metal=max(metal,edge_wear);
		} else {
			float fissure=1.-smoothstep(.002,.015+px,seam);
			float flake=1.-smoothstep(.01,.26,distance_edge+.18*(dirt.r-.5));
			col*=1.-soot*(.91-.52*dirt.g);
			col+=vec3(.16,.136,.118)*flake*dirt.g;
			col*=1.-.85*fissure*soot;
			// UV2.x follows the true voxel rim even after a second hit.
			float chipped=smoothstep(.19,.91,UV2.x)*step(30.,detail);
			col=mix(col,vec3(.32,.30,.265)*(.4+dirt.r),chipped*.78);
			rough=mix(rough,.97,soot);
		}
	}
	if(code.y>=1. && !section){
		vec2 uv_impact=metric*vec2(.37,.54)+key;
		vec3 grit=texture(stone_tex,uv_impact).rgb;
		float crushed=1.-smoothstep(.0,.44+.4*grit.g,min(edge.x,edge.y)+.5*(grit.r-.5));
		float seams=abs(fract(metric.x*.82+metric.y*.41+grit.g*.32+key)-.5);
		float split=1.-smoothstep(.003,.016+fwidth(seams),seams);
		split*=1.-smoothstep(.018,.1,pixel.x);
		// Racked windows retain their reflective face and the room behind
		// them. Powder gathers on the glass only near the damaged seal.
		float dust=kind==2. ? crushed*(.045+.12*grit.b)*min(1.,floor(code.y)*.25)
			: clamp(.12+.36*grit.b+.29*crushed,0.,1.);
		col=mix(col,vec3(.19,.16,.134)*(.38+grit.r),dust);
		col*=1.-crushed*(.19+.56*split);
		light*=kind==2. ? 1.-.22*floor(code.y) : .08;
		rough=mix(rough,.93,dust);
	}
	// Propagating fissures are bounded by the live panel damage front.
	// Missing material comes from the matching voxel surface, not alpha.
	bool racked = code.w<0. && kind==2.;
	if ((racked || code.y>=2.) && !section && !trim) {
		float reach = clamp((floor(code.y)-1.)*.34,.20,1.);
		vec2 q = st;
		if (racked ? code.z<0. : key>.5) q.x=1.-q.x;
		float tip = smoothstep(-.035,.035,reach-q.x);
		// Unequal straight runs and narrow secondary fissures. Keep the
		// branching point pinned to the primary line as it advances.
		float split_x = .22+.34*variation;
		vec2 tooth = abs(fract(q.x*vec2(3.3+key,11.4+variation)+key*vec2(7.,21.))-.5)-.25;
		float cut = q.y-(.97-.22*variation)+q.x*(.59+.36*key);
		cut += dot(tooth,vec2(.15,.053));
		float fork = abs(cut-(.48+.29*variation)*(q.x-split_x))+.75*max(0.,split_x-q.x);
		float gap = min(abs(cut),fork);
		float px = clamp(fwidth(cut),.002,.058);
		float line = tip*(1.-smoothstep(.002,.005+.65*px,gap));
		if (kind==2.) {
			float star = (1.-smoothstep(.0,.004+px,abs(cut+1.29*(q.x-split_x))))*tip;
			if (racked) {
				float feather = abs(cut+.24*abs(q.x-split_x)+tooth.y*.08);
				float edge_line = 1.-smoothstep(.004,.016+px,feather);
				star += edge_line*tip*(.7+.3*variation);
				float crazing = tip*(1.-smoothstep(.015,.16+.06*key,gap));
				col=mix(col,vec3(.46,.54,.55),.28*crazing);
			}
			float glint = .5+.46*texture(stone_tex,metric*.52+key).r;
			col += vec3(.19,.26,.29)*glint*(line+.66*star);
			rough += .26*tip;
		} else {
			col *= 1.-.85*line;
			col += vec3(.084,.065,.047)*tip*(1.-smoothstep(.0,.06+px,gap))*(1.-line);
		}
	}
	if(frame_only && !section) {
		#ifndef DETACHED_SLAB
		if(detail!=30. && detail!=31.) discard;
		#endif
		col=detail==30.?vec3(.93,.41,.04):vec3(.135,.215,.245);
		light=col*.14;
	}
	ALBEDO=col;
	ROUGHNESS=rough;
	METALLIC=metal;
	SPECULAR=shine;
	EMISSION=light;
}
