// Same stream, crack and heat response as SourceArt/Finish/Shaders/Magma.ush.
// Positions in metres, Y up. The rigid pool surface is also the damage surface.
{
vec2 p=vLava.xz+vec2(16.,57.)+vLava.y*vec2(.57,.82);
vec2 stream=vec2(dot(p,vec2(.8,.6)),dot(p,vec2(-.6,.8)));
float t=clock;
vec2 drift=stream-vec2(.32,.047)*t;
vec3 eddy=texture2D(crust,drift/46.7).rgb;
vec2 bent=drift+vec2(2.3,1.35)*(eddy.gb-vec2(.48,.60));
bent.y+=.65*sin(.44*drift.x+.21*t+.75*eddy.r);
vec3 skin=texture2D(crust,bent*vec2(.073,.142)).rgb;
vec2 wrinkles=bent+(.62*skin.rg+.24*eddy.br);
vec3 clinker=texture2D(wallRock,wrinkles*.174).rgb;
vec3 pores=texture2D(crust,wrinkles.yx*.57).rgb;
float roughRock=saturate(.5+(clinker.g-.50)*3.7);
float fold=wrinkles.y*3.74+1.73*skin.b+.58*pores.r+.29*t;
float ridges=.5+.5*cos(fold);
vec3 under=texture2D(crust,
                  (wrinkles+vec2(-.53,.07)*t)*vec2(.13,.38)).rgb;

// Crack the crust locally and advect the incandescent wake away from the
// actual interface. No screen-space circles or hit effects on the far wall.

float agitation=0.;
for(int k=0;k<2;k++){
    vec4 s=wakes[k];
    vec3 off=vLava-s.xyz;
    off.y*=1.65;
    float q=length(off)/max(1.,s.w);
    float hasWake=step(1.,s.w);
    float wake=1.-smoothstep(.20,1.45,q+.49*(pores.g-.5)+.63*(skin.b-.6));
    agitation=max(agitation,wake*hasWake);
}

// Hot channels run between sheared rafts. Secondary rifts open across
// stretched folds and disappear into older, thicker and darker scoria.
float crustDepth=dot(eddy.bgr-vec3(.60,.48,.52),vec3(.49,.60,.37))
                +.57*(skin.g-.48)+.19*(roughRock-.5)+.17*(pores.b-.60);
float thin=1.-smoothstep(-.43,.20,crustDepth);
float fissure=1.-smoothstep(.012,.102,abs(skin.b-.48+.09*(roughRock-.5)));
float tear=pow(ridges,11.)*smoothstep(.22,.79,under.g+.43*thin);
float breakout=1.-smoothstep(-.34,-.075,crustDepth-.23*agitation);
float melt=saturate(max(breakout,max(tear*.88,fissure*(.25+.75*thin)))+
                    agitation*(.21+.42*under.r));
float heat=saturate(melt*(.66+.36*under.g+.12*pores.g)+thin*.063);
float ember=heat*heat;
float whiteHot=ember*ember*ember;
vec3 lit=vec3(.021,.0014,.00045)*(.19+.81*thin)
    +vec3(1.84,.055,.002)*ember+vec3(4.83,.92,.026)*whiteHot
    +vec3(2.74,1.43,.24)*whiteHot*whiteHot*whiteHot;
vec3 rock=mix(vec3(.012,.010,.009),vec3(.072,.065,.060),
                 (.16+.84*roughRock)*(.65+.35*pores.r));
rock=mix(rock,vec3(.104,.017,.004),melt);
float rough=mix(.64+.22*pores.b,.28+.13*under.r,melt);

// Relief in cm perturbs the reflected sky and local lights. The actual
// immersion surface stays at the same elevation as the contact solver.
float h=(1.-melt)*(5.4*roughRock+3.5*pores.r+4.2*ridges)+6.*crustDepth
        +melt*1.6*under.g;

vec3 dx=dFdx(-vViewPosition),dy=dFdy(-vViewPosition);
vec3 tx=cross(dy,normal),ty=cross(normal,dx);
float determinant=dot(dx,tx);
vec3 grad=sign(determinant)*(dFdx(h)*tx+dFdy(h)*ty)*.01/max(abs(determinant),1.e-8);
normal=normalize(normal-grad*min(1.,.86*inversesqrt(max(1.e-6,dot(grad,grad)))));
diffuseColor.rgb=rock;
roughnessFactor=rough;
totalEmissiveRadiance+=lit;
}