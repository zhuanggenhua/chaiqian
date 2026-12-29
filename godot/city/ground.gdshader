shader_type spatial;

// Metres, y-up. RGB is the same independent asphalt / cracked concrete /
// road wear scan used by three/src/avenue-paving.glsl.
uniform sampler2D scan : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 campus = vec3(0.0);
varying vec2 street;

void vertex() {
	street = VERTEX.xz;
}

float line(float distance, float radius, float width) {
	return 1.0 - smoothstep(radius - width, radius + width, abs(distance));
}

// Each surface keeps a fixed pitch, even inside the narrow border strip.
// Interpolating the pitch would squeeze many complete tiles into 30 cm.
vec3 paving(vec2 p, vec2 grid, vec2 pixels) {
	vec2 tile = p / grid;
	vec2 joint = abs(fract(tile + 0.5) - 0.5) * grid;
	vec2 distance_px = joint / pixels;
	float width = max(pixels.x, pixels.y);
	float seam = line(min(joint.x, joint.y), 0.017, width * 0.60) * min(1.0, 0.05 / width);
	float seed = fract(dot(floor(tile), vec2(0.3827,0.7357)));
	seed = mix(0.5, seed, smoothstep(0.0, 0.75, min(distance_px.x, distance_px.y)));
	return mix(vec3(0.226,0.219,0.202), vec3(0.296,0.293,0.275), seed) * (1.0 - seam*0.51);
}

void fragment() {
	vec2 p = street;
	vec2 a = abs(p);
	vec3 grit = texture(scan, p * 0.71 + vec2(0.17, 0.31)).rgb;
	vec3 patch = texture(scan, vec2(p.y, -p.x) * 0.104 + 0.27).rgb;
	vec3 stock = texture(scan, vec2(0.026*p.x + 0.008*p.y, 0.041*p.y - 0.005*p.x) + vec2(0.38,0.20)).rgb;
	float wear = 0.46 * grit.b + 0.31 * patch.b + 0.23 * patch.g;
	float variation = 0.41 + 0.76 * patch.g + 0.42 * grit.g;
	vec2 pixels = max(fwidth(p), vec2(0.003));
	vec2 road_dist = abs(a - 32.0);
	vec2 other = abs(a - 93.0);
	// In the office park the through boulevard gives way to narrower
	// access roads. Keep road UVs in metres on each undisturbed axis.
	if (campus.x>0.5) {
		if (p.y<0.0) {
			float lane=abs(p.y+0.5*campus.y+0.58);
			if (campus.x>1.5) {
				lane=min(lane,abs(p.y+1.5*campus.y+0.58));
				other.y=abs(p.y+98.0);
			}
			road_dist.y=2.0*lane;
		}
		if (campus.x<1.5 && p.x>0.) road_dist.x=2.0*abs(p.x-campus.z*.5);
	}
	road_dist = min(road_dist, other);
	bool east_west = road_dist.y < road_dist.x;
	vec2 uv = east_west ? vec2(p.x, road_dist.y) : vec2(-p.y, road_dist.x);
	vec2 aa = (east_west ? pixels : pixels.yx) * 0.58;
	float transverse = uv.y;
	float along = uv.x;
	float cross_dist = max(road_dist.x, road_dist.y);
	float intersection = smoothstep(7.6, 8.4, cross_dist);
	float wheel = abs(fract(transverse / 3.5) - 0.5) * 3.5;
	float tire = line(wheel - 0.81 + (stock.g - 0.5) * 0.24, 0.28, aa.y + 0.17);
	float repair = smoothstep(0.44, 0.69, 0.59*stock.b + 0.26*patch.b + 0.15*stock.g);
	vec3 binder = mix(vec3(0.081,0.079,0.074), vec3(0.038,0.045,0.052), repair);
	vec3 asphalt = binder * (0.47 + 0.67*grit.r + 0.58*patch.r) * (1.0 - tire*0.14);
	float shoulder = line(transverse - 7.0, 0.087, aa.y);
	float dash = line(transverse - 3.50, 0.085, aa.y) * line((fract(along / 8.0) - 0.5) * 8.0, 1.5, aa.x);
	float zebra = line(cross_dist - 10.0, 1.48, aa.x) * line(fract(transverse) - 0.5, 0.242, aa.y);
	float stop = line(cross_dist - 12.75, 0.17, aa.x);
	float median = line(transverse - 0.16, 0.078, aa.y);
	float on_road = 1.0 - smoothstep(7.44 - aa.y, 7.44 + aa.y, transverse);
	float paint = max(zebra, max(max(shoulder, median), max(dash, stop)) * smoothstep(11.75, 12.6, cross_dist));
	paint *= intersection * smoothstep(0.18, 0.56, wear) * (1.0 - smoothstep(0.23, 0.55, aa.y));
	vec3 ink = mix(vec3(0.56,0.55,0.52), vec3(0.71,0.415,0.076), median * (1.0 - zebra));
	asphalt = mix(asphalt, ink * (0.55 + 0.58 * wear), paint);
	float pit = length(vec2((fract((along + 3.6) / 23.0) - 0.5)*23.0, transverse - 5.15));
	float hatch = 1.0 - smoothstep(0.37 - aa.x, 0.37 + aa.x, pit);
	float rim = line(pit-0.31, 0.047, aa.y);
	asphalt = mix(asphalt, vec3(0.077,0.071,0.057) * (1.0 - 0.69 * rim) * (0.67+grit.g), hatch * intersection);
	float channel = smoothstep(7.07-aa.y, 7.07+aa.y, transverse);
	float grate = line(fract(along/9.0)*9.0 - 4.5, 0.42, aa.x);
	asphalt = mix(asphalt, vec3(0.13,0.125,0.119)*(0.77+patch.r*0.53)*(1.0-0.76*grate), channel * intersection);
	// Concrete expansion joints stop at the edge of the demolition parcel.
	float plaza = 1.0 - smoothstep(18.9, 19.2, max(a.x, a.y));
	vec3 walk = mix(paving(p, vec2(1.4,0.86), pixels),
			paving(p, vec2(3.6,4.8), pixels)*0.78, plaza) * variation;
	float kerb = line(transverse - 7.64, 0.17, aa.y);
	walk = mix(walk, vec3(0.37,0.36,0.33) * variation, kerb);
	float turf = smoothstep(12.0,12.25,transverse) * smoothstep(46.0,46.4,max(a.x,a.y));
	turf *= 1.0 - smoothstep(82.0,82.5,max(a.x,a.y));
	vec3 lawn = mix(vec3(0.035,0.06,0.024),vec3(0.119,0.14,0.057),smoothstep(0.34,0.7,stock.g * 0.62 + patch.g * 0.38));
	if (campus.x>0.5) {
		vec2 path = abs(p-vec2(2.5,-campus.y));
		float pad = max(path.x-16.7,path.y-14.);
		vec2 rear = abs(p-(campus.x>1.5 ? vec2(-1.5,-campus.y*2.) : vec2(campus.z,2.)));
		pad=min(pad,max(rear.x-16.7,rear.y-14.));
		turf*=smoothstep(0.,.35,pad);
	}
	walk = mix(walk, lawn * (0.46 + 0.96 * grit.r), turf);
	vec3 material = mix(walk, asphalt, on_road);
	float fade = smoothstep(116.0, 153.0, max(a.x,a.y));
	material = mix(material, vec3(0.126,0.131,0.115) * variation, fade);
	// The road continues between the front parcels to the next cross street.
	material = mix(material, asphalt, on_road * fade * (1.0 - smoothstep(153.0,159.0,max(a.x,a.y))));
	material *= 1.0 - 0.39 * smoothstep(105.0,121.0,max(a.x,a.y));
	ALBEDO = material;
	ROUGHNESS = mix(0.84, 0.68 - 0.095*repair - 0.073*tire + 0.15 * (grit.r - 0.5), on_road);
	SPECULAR = 0.21;
	vec2 bump = (grit.rg - 0.5) * 0.20 + (patch.rg - 0.5) * 0.09;
	NORMAL = normalize(NORMAL + mat3(VIEW_MATRIX) * vec3(bump.x, 0.0, bump.y));
}
