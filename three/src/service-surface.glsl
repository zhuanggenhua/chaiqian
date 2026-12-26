// Generated from UE SourceArt/Finish/Shaders/Service.ush by Tools/Finish/ServiceShared.py
// UV0 follows the member; UV1 holds face span, header flag and a fixed bay key.
vec3 N=normalize(NormalWS.xyz);
vec2 st=UV.xy;
float span=max(.05,Panel.x);
float key=fract(Panel.y);
vec2 p=st*vec2(span,2.4);
vec3 grain=texture2D(Scan,p/2.35+key).rgb;
vec3 wear=texture2D(Alloy,p/vec2(1.75,3.25)+key).rgb;
vec3 tangent=normalize(abs(N.z)>.98?vec3(1,0,0):vec3(-N.y,N.x,0));
vec3 up=cross(N,tangent);
vec3 color=vec3(.43,.419,.38)*(.61+.48*grain.r+.13*grain.g);
float rough=.65+.18*grain.b;
float metal=.014;
float relief=.125;
vec3 lit=vec3(0.);
vec2 margin=min(st,1.-st);
vec2 fw=max(fwidth(st),.0001);
float bevel=smoothstep(.003,.011+max(fw.x,fw.y),min(margin.x,margin.y));
if(Kind<.5){
    vec2 slab=vec2(st.x*max(1.,round(span/1.45)),st.y*2.);
    vec2 joint=abs(fract(slab+.5)-.5);
    float grout=smoothstep(.002,.009+fwidth(slab.x),joint.x);
    float runoff=texture2D(Scan,p*vec2(.83,.09)).g;
    color*=mix(.52,1.,grout)*(.77+.25*runoff+.11*bevel);
    rough-=.12*(1.-runoff);
}else if(Kind<2.5){
    vec2 room=vec2(fract(st.x*2.),st.y);
    vec2 edge=min(room,1.-room);
    float seed=fract(key*7.11+floor(st.x*2.)*.47);
    vec2 ray=-vec2(dot(tangent,ViewDir.xyz),dot(up,ViewDir.xyz))/max(.15,abs(dot(N,ViewDir.xyz)));
    ray*=vec2(2.85/span,.62);
    vec2 solve=(step(0.,ray)-room)*sign(ray)/max(vec2(.0001),abs(ray));
    float depth=saturate(min(solve.x,solve.y));
    vec2 back=room+ray*depth;
    float frame=smoothstep(.006,.024+fw.x,edge.x)*smoothstep(.013,.034+fw.y,edge.y);
    float valance=smoothstep(.78,.81,room.y);
    float blind=step(1.-.43*seed,room.y)*(1.-smoothstep(.01,.036,fw.y));
    float slats=blind*smoothstep(.32,.65,fract(room.y*38.));
    float fixture=step(.83,back.y)*step(back.y,.874)*step(abs(back.x-.5),.34);
    float desk=step(back.y,.29)*step(abs(back.x-.56),.35);
    float screens=step(abs(back.x-.39),.104)*step(abs(back.y-.36),.063);
    float divider=step(abs(back.x-.75),.013);
    float occupancy=(seed<.29?.078:1.)*(Kind<1.5?.72:1.);
    vec3 lamp=seed>.57?vec3(.60,.82,1.):vec3(1.,.607,.296);
    float transmission=(.28+.72*depth)*(1.-.7*desk)*(1.-.86*screens)*(1.-.5*divider)*(1.-.54*slats);
    color=mix(vec3(.035,.045,.062),vec3(.041,.112,.166)*(.62+.46*grain.r)+slats*.046,frame);
    float strip=1.-smoothstep(.006,.012+fw.y,abs(room.y-.924));
    lit=Power*frame*lamp*(occupancy*transmission*(.49+.38*valance+1.65*fixture)+strip*.92);
    rough=mix(.33,.12+.11*grain.g,frame);
    metal=mix(.67,.18,frame);
    relief=.016;
}else{
    color=vec3(.121,.178,.218)*(.62+.66*wear.r+.28*(1.-bevel));
    rough=.215+.31*wear.g;
    metal=.77-.24*wear.b;
    relief=.054;
    if(Panel.y>=2.){
        float strip=1.-smoothstep(.061,.098+fw.y,abs(st.y-.28));
        lit=Power*vec3(2.1,1.61,1.03)*strip*smoothstep(.01,.03,margin.x);
    }
}
vec2 slope=Kind>2.5?wear.rg-.5:grain.rg-.5;
vec3 bump=normalize(N+relief*(slope.x*tangent+slope.y*up));
