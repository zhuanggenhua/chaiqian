shader_type spatial;
render_mode cull_disabled;
uniform sampler2D scan: repeat_enable,filter_linear_mipmap_anisotropic;
varying vec3 pos;
varying vec3 face;
// All vertices in a face carry the same categorical material. Interpolating
// before truncation can turn asphalt (3) into concrete (2) on moving views.
varying flat float kind;
instance uniform float built_to=500.0;
void vertex(){
	pos=VERTEX;
	face=NORMAL;
	kind=round(COLOR.a*255.0);
}
float joint(vec2 pt, float linewidth){
	vec2 edge=abs(fract(pt)-0.5);
	vec2 aa=clamp(fwidth(pt),vec2(.001),vec2(.45));
	vec2 gap=smoothstep(vec2(.5-linewidth)-aa,vec2(.5-linewidth)+aa,edge);
	return max(gap.x,gap.y)*(1.0-smoothstep(.15,.42,max(aa.x,aa.y)));
}
void fragment(){
	if(pos.y>built_to) discard;
	vec3 n=abs(face);
	vec2 uv=n.y>max(n.z,n.x)?pos.xz:vec2(n.x>n.z?pos.z:pos.x,pos.y);
	vec3 grain=texture(scan,uv*.65).rgb;
	vec3 fade=texture(scan,uv*.12).rgb;
	vec3 rgb=pow(COLOR.rgb,vec3(2.2));
	float m=0.;
	float r=.62;
	float glow=0.;
	float noise=(grain.g-.47)*.26+(fade.g-.45)*.16;
	float shade=1.+noise*.44;
	int k=int(kind);
	if(k==1){
		r=.37+noise*.6;
		m=.42;
		shade=1.+noise;
	}else if(k==2 || k==3 || k==8 || k==9){
		r=.87;
		shade=1.+noise*1.45;
		if(k==8)shade*=1.-.38*joint(uv/vec2(.40,.20),.012);
		if(k==9){
			vec2 grid=uv/vec2(.255,.09);
			grid.x+=mod(floor(grid.y),2.)*.5;
			shade*=1.-.51*joint(grid,.033);
			shade*=.94+.12*fract(sin(dot(floor(grid),vec2(43.52,65.3)))*4567.8);
		}
		if(k==2)shade*=1.-.13*joint(uv/vec2(2.7,1.8),.003);
		if(k==3)shade*=.9+grain.b*.22;
		if(n.y<.4) shade*=1.-.23*exp(-max(0.,pos.y)*2.);
	}else if(k==4){
		r=.135+noise*.27;
		m=.28;
		vec3 ray=mat3(INV_VIEW_MATRIX)*reflect(-VIEW,NORMAL);
		float t=clamp(ray.y*2.+.4,0.,1.);
		vec2 grid=ray.xy*vec2(7.,28.)+ray.zy*4.;
		vec2 c=floor(grid);
		float silhouette=step(ray.y,.15+.21*fract(sin(c.x*56.67)*235.));
		float window=step(.21,fract(grid.x))*step(.22,fract(grid.y));
		vec3 reflection=mix(vec3(.15,.18,.2),vec3(.41,.66,.92),t);
		reflection*=1.-silhouette*(.22+.58*window);
		rgb=mix(rgb*.58,reflection,.21);
		glow=.15;
	}else if(k==5){
		r=.94;
	}else if(k==6){
		shade=.9+.23*texture(scan,uv*vec2(.36,4.)).g;
		r=.79;
	}else if(k==7){
		glow=.91;
	}else if(k==10){
		shade=1.+noise*2.25;
		r=.93;
	}
	ALBEDO=rgb*shade;
	EMISSION=rgb*glow;
	METALLIC=m;
	ROUGHNESS=r;
}
