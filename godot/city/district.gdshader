shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D scan : repeat_enable, filter_linear_mipmap;
varying vec3 pos;
varying vec3 facing;

void vertex() {
	pos = VERTEX;
	facing = NORMAL;
	// UV2 contains each parcel's centre. Keep the shadow pass consistent
	// with the orbit camera when it crosses the neighbouring streets.
	vec3 eye = MAIN_CAM_INV_VIEW_MATRIX[3].xyz;
	float distance_xz = max(length(eye.xz), 1.0);
	vec2 axis = eye.xz / distance_xz;
	float along = dot(UV2, axis);
	float lateral = abs(dot(UV2, vec2(axis.y, -axis.x)));
	bool parcel = along > 90.0 && along < distance_xz + 27.0 &&
			lateral < 37.0 && eye.y * (along - 24.0) < 58.0 * distance_xz;
	bool overpass = UV2 == vec2(0.0) && eye.x > 82.0 && eye.y * 78.0 < 18.0 * eye.x;
	if (parcel || overpass) {
		VERTEX = vec3(0.0, -12.0, 0.0);
	}
}

float hash(vec2 cell) {
	vec3 a = fract(cell.xyx * vec3(0.1031, 0.1030, 0.0973));
	a += dot(a, a.yzx + 33.33);
	return fract((a.x + a.y) * a.z);
}

void fragment() {
	float seed = UV.y;
	float height = max(1.0, abs(UV.x));
	float across = abs(facing.x) > abs(facing.z) ? pos.z : pos.x;
	vec2 plane = vec2(across, pos.y);
	vec2 panel = (plane + vec2(seed * 9.0, 0.28)) / vec2(2.8 + 0.82 * seed, height);
	vec2 footprint = max(fwidth(panel), vec2(0.0001));
	vec2 cell = floor(panel);
	vec2 room = fract(panel);
	vec2 edge = min(room, 1.0 - room);
	vec3 stock = texture(scan, plane * 0.067).rgb;
	float run = texture(scan, plane * vec2(0.36, 0.019) + seed).g;
	vec3 tint = COLOR.rgb * (0.43 + 0.51 * stock.g + 0.33 * run);
	float shine = 0.0;
	if (abs(UV.x) > 0.5 && abs(facing.y) < 0.41) {
		float business = step(0.0, UV.x);
		float suite = hash(vec2(floor(cell.x / 4.0) + seed, cell.y));
		float shade = hash(cell + seed * 10.0);
		float floor_light = hash(vec2(cell.y, seed));
		float seam = smoothstep(0.0, 0.18 + footprint.y, room.y) * (1.0 - smoothstep(0.88 - footprint.y, 1.0, room.y));
		vec2 inset = mix(vec2(0.151, 0.179), vec2(0.031, 0.104), business);
		vec2 frame = smoothstep(inset - footprint * 0.45, inset + footprint * 0.45, edge);
		float pane = frame.x * frame.y;
		float mullion = smoothstep(0.018 - footprint.x, 0.018 + footprint.x, abs(room.x - 0.5));
		pane *= mix(0.55, 1.0, mullion);
		vec3 masonry = mix(tint, vec3(0.119, 0.13, 0.14) + 0.08 * seed, business);
		float brick = step(0.74, seed) * (1.0 - business);
		masonry = mix(masonry, vec3(0.15, 0.055, 0.039) * (0.58 + 0.67 * stock.g), brick);
		masonry *= mix(vec3(0.71, 0.77, 0.81), vec3(1.0), smoothstep(0.15, 0.5, seed));
		masonry *= 0.69 + 0.26 * seam;
		vec3 glass = mix(vec3(0.031, 0.049, 0.064), vec3(0.106, 0.157, 0.19), seed);
		glass *= (0.48 + 0.57 * suite + 0.39 * floor_light) * (0.84 + 0.31 * shade);
		float blind = smoothstep(0.67, 0.78, shade) * smoothstep(0.04, 0.09 + footprint.y, room.y - floor_light * 0.86);
		glass = mix(glass, vec3(0.19, 0.18, 0.16), blind * 0.64);
		glass *= 1.0 - 0.41 * smoothstep(0.64, 0.91, room.y);
		// Ground-floor commercial glazing, soffit and metal shadow line.
		float shops = 1.0 - step(1.0, cell.y);
		float entrance = smoothstep(0.04, 0.11, edge.x) * (1.0 - smoothstep(0.73, 0.87, room.y));
		masonry = mix(masonry, mix(vec3(0.03,0.036,0.035),vec3(0.16,0.074,0.054),seed), shops);
		pane = mix(pane, entrance, shops);
		shine = pane * (0.56 + 0.37 * business);
		tint = mix(masonry, glass, pane);
		tint *= 0.90 - 0.27 * shops;
		float sill = (1.0-smoothstep(0.018,0.043+footprint.y,abs(room.y-inset.y))) * frame.x;
		tint += vec3(0.14,0.133,0.122) * sill;
		EMISSION = vec3(0.093, 0.066, 0.041) * step(0.94, suite) * pane;
	}
	float contact = smoothstep(-0.4, 8.3, pos.y);
	ALBEDO = tint * (0.39 + 0.61 * contact);
	ROUGHNESS = mix(0.77, 0.24, shine);
	METALLIC = 0.15 * shine;
	SPECULAR = mix(0.30, 0.57, shine);
}
