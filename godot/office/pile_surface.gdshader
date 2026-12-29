shader_type spatial;
render_mode cull_disabled, diffuse_burley;
uniform sampler2D mineral : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D worn : filter_linear_mipmap, repeat_enable;
varying vec3 metric;
varying vec2 local;
varying flat vec2 key;
varying flat vec2 fracture;
void vertex(){
	vec3 size = vec3(length(MODEL_MATRIX[0].xyz),length(MODEL_MATRIX[1].xyz),length(MODEL_MATRIX[2].xyz));
	metric = VERTEX*size;
	local = VERTEX.xz;
	key = INSTANCE_CUSTOM.rg;
	fracture = INSTANCE_CUSTOM.ba;
}

void fragment(){
	vec2 uv = metric.xz+metric.y*vec2(.73,.89)+key*11.;
	vec3 rock = texture(mineral,uv*.67).rgb;
	float grain = texture(mineral,uv*4.6).g;
	vec3 cool = vec3(.269,.277,.281);
	vec3 sand = vec3(.495,.457,.401);
	vec3 stone = mix(vec3(.184,.169,.15),mix(cool,sand,key.y),COLOR.r);
	vec3 color = stone*(.34+.82*rock.r+.33*grain)*(.58+.65*key.x)*(.34+.75*COLOR.b);
	if (fracture.x>.25) {
		// Preserve the bed-joint axis if a daughter piece is turned
		// when choosing its longest collider axis.
		vec2 pt=fracture.x<.75 ? metric.zx : metric.xz;
		pt+=metric.y*vec2(.65,.025)+key;
		vec2 cells=pt/vec2(.255,.105);
		cells.x+=mod(floor(cells.y),2.)*.5;
		float hue=fract(dot(floor(cells),vec2(.411,.776)));
		vec2 edge=abs(fract(cells+.5)-.5)*vec2(.255,.105);
		float seam=min(edge.x,edge.y);
		float mortar=1.-smoothstep(.001,.008+.6*min(.015,fwidth(seam)),seam);
		vec3 clay=mix(vec3(.205,.047,.019),vec3(.514,.163,.056),hue);
		vec3 red=mix(clay,vec3(.38,.318,.235),mortar*.85);
		float spall=length(local*1.19)+.28*grain+.39*fracture.y+.25*key.x;
		float render=COLOR.r*(1.-smoothstep(.45,.68,spall));
		color=mix(red,vec3(.56,.504,.432),render)*(.34+.76*grain+.55*rock.r)*COLOR.b;
		ROUGHNESS=.93;
		METALLIC=0.;
	} else if (COLOR.g>.6) {
		vec3 steel = texture(worn,uv*.84).rgb;
		color = mix(vec3(.014,.021,.026),vec3(.08,.092,.096),steel.r);
		color = mix(color,vec3(.148,.046,.013),smoothstep(.26,.76,steel.g*grain*1.92));
		ROUGHNESS = .39+.37*steel.g;
		METALLIC = .63;
	} else {
		float aggregate=(1.-smoothstep(.24,.59,COLOR.r))*smoothstep(.49,.73,grain);
		color=mix(color,vec3(.46,.419,.356)*rock.g,aggregate*.67);
		vec2 v = local+(key-.5)*.29;
		// Two torn joints meet at a chipped core, then fan apart.
		float angle = key.x*5.7;
		vec2 u = vec2(cos(angle),sin(angle));
		float along = dot(v,u);
		float normal = dot(v,vec2(-u.y,u.x));
		float crack = abs(normal+.16*abs(along)+.025*sin(along*36.)+.056*(rock.g-.46));
		float branch = abs(along-.42*normal+.039*(grain-.61));
		float fault = min(crack,branch+.007+max(0.,-normal));
		float width = clamp(fwidth(fault),.004,.054);
		float gap = 1.-smoothstep(.003,.012+width*.6,fault);
		float stain = 1.-smoothstep(.016,.056+width+rock.g*.04,fault);
		color *= 1.-(.49*gap+.22*stain)*smoothstep(.30,.53,COLOR.r);
		ROUGHNESS = .94;
		METALLIC = .0;
	}
	ALBEDO = color;
	if (!FRONT_FACING) NORMAL = -NORMAL;
}
