shader_type spatial;
render_mode skip_vertex_transform, cull_disabled, depth_draw_never, specular_disabled;

// Packed South Street turbulence: density, large eddies, small eddies, grit.
uniform sampler2D turbulence : repeat_enable, filter_linear_mipmap;
uniform sampler2D scene_z : hint_depth_texture, repeat_disable, filter_nearest;
varying flat vec4 state; // Seed, relative age, alpha, plume kind
varying flat float softness;
varying vec3 projected; // Unnormalized ellipsoid ray, or jet UV and world height.
varying flat vec3 ray_origin;
varying flat float center_height;
varying flat vec3 radii;

void vertex() {
	state = INSTANCE_CUSTOM;
	vec3 center = MODELVIEW_MATRIX[3].xyz;
	vec3 axis = MODELVIEW_MATRIX[1].xyz;
	float width = length(MODELVIEW_MATRIX[0].xyz);
	softness = clamp(width * 0.14, 0.12, 2.5);
	vec2 local = VERTEX.xy * 2.0;
	center_height = MODEL_MATRIX[3].y;
	radii = .5 * vec3(width, length(axis), width);
	if (state.w == 2.0 || state.w == 3.0) {
		// Draw a conservative screen bound at the near side. In the
		// fragment stage the optical path ends at the first opaque face.
		float z = max(-center.z,.01);
		// The two tangent slopes along any screen direction n are
		// (dot(n,b) +/- sqrt(dot(n,W*n))) / denom. Map a circumscribed
		// polygon through a square root of W, retaining the off-axis tilt.
		vec3 up_axis = VIEW_MATRIX[1].xyz;
		float w2 = radii.x*radii.x;
		float delta = radii.y*radii.y-w2;
		vec3 diag = vec3(w2)+delta*up_axis*up_axis;
		float denom = z*z-diag.z;
		if (denom>max(.001,.001*diag.z) && center.z<0.0) {
			vec2 b = center.xy*z+delta*up_axis.xy*up_axis.z;
			// Expanded discriminant avoids subtracting two large terms
			// for small, distant clouds. W = L * transpose(L).
			vec2 tilt = center.xy*up_axis.z+z*up_axis.xy;
			vec2 diag_w = w2*(denom+center.xy*center.xy)+delta*(tilt*tilt-w2*up_axis.xy*up_axis.xy);
			float xy = w2*center.x*center.y+delta*(tilt.x*tilt.y-w2*up_axis.x*up_axis.y);
			vec2 l0 = vec2(diag_w.x,xy)*inversesqrt(max(1.e-14,diag_w.x));
			float yy = diag_w.y-l0.y*l0.y;
			vec2 offset = l0*local.x+vec2(0.,sqrt(max(0.,yy))*local.y);
			if (yy<.001*diag_w.y) {
				// The camera almost touches a tangent plane. Use the
				// axis bounds when the second eigenvalue loses precision.
				offset = sqrt(max(diag_w,vec2(0.)))*local/max(abs(local.x),abs(local.y));
			}
			vec2 slope = (b+offset*1.002)/denom;
			float near_z = max(0.16,z-sqrt(max(0.,diag.z)));
			VERTEX = vec3(slope*near_z,-near_z);
		} else {
			// If the camera slices the volume, the silhouette is unbounded.
			vec2 square = local/max(abs(local.x),abs(local.y));
			VERTEX = vec3(square*.16/vec2(PROJECTION_MATRIX[0].x,PROJECTION_MATRIX[1].y),-.16);
		}
		// This transform is linear across the hull. Normalize only after
		// interpolation to retain the exact optical length on oblique rays.
		projected = (mat3(INV_VIEW_MATRIX)*VERTEX) / radii;
		ray_origin = (CAMERA_POSITION_WORLD-MODEL_MATRIX[3].xyz) / radii;
	} else {
		ray_origin = vec3(0.);
		// Project the velocity axis. Jets pointing at the observer shorten
		// while those seen across the opening keep their full length.
		vec2 tang = axis.xy * -center.z + center.xy * axis.z;
		vec2 up = length(tang) > 0.0001 ? normalize(tang) : vec2(0.0, 1.0);
		float stretch = length(axis);
		if (state.w == 1.0) {
			float side = length(cross(normalize(axis), normalize(center)));
			stretch = mix(width, stretch, side);
		}
		vec2 plane = mat2(vec2(up.y, -up.x), up) * (VERTEX.xy * vec2(width, stretch));
		VERTEX = center + vec3(plane, 0.0);
		float spin = 6.283185 * state.x + (state.x - 0.5) * state.y * 2.0;
		projected.xy = mat2(vec2(cos(spin), sin(spin)), vec2(-sin(spin), cos(spin)))
			* (0.43 * local) + vec2(state.x, 7.0 * state.x);
		projected.z = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).y;
	}
	NORMAL = vec3(0.0, 0.0, 1.0);
	state.z *= smoothstep(0.35, 3.2, -center.z);
}

// Forward+ reversed depth. Only sample depth for rays inside the plume.
float surface_depth(vec2 uv, mat4 inv_projection) {
	float z = textureLod(scene_z, uv, 0.0).r;
	vec4 hit = inv_projection * vec4(uv * 2.0 - 1.0,z,1.0);
	return -hit.z/max(hit.w,1.e-6);
}

void fragment() {
	vec2 q = vec2(UV.x - 0.5, 0.5 - UV.y) * 2.0;
	float age = state.y;
	bool rolling = state.w == 2.0 || state.w == 3.0;
	float r2 = dot(q, q);
	if (!rolling && r2 >= 1.0) {
		discard;
	}
	float contact = 1.0;
	vec2 domain = projected.xy;
	float height = projected.z;
	vec3 shell = vec3(q,0.65 + 0.38*(1.0-r2));
	float optical_scale = 1.0;
	if (rolling) {
		// Ray/ellipsoid intersection in world space. The same dust bank
		// can wrap a girder and cover the pavement at a grazing angle.
		// Solve directly on the unit sphere. Reuse the unit direction
		// for the cross-section instead of normalizing the ray twice.
		float ray_scale = inversesqrt(dot(projected,projected));
		vec3 rd = projected*ray_scale;
		vec3 ro = ray_origin;
		float mid = -dot(ro,rd);
		vec3 nearest = ro + mid*rd;
		r2 = dot(nearest,nearest);
		if (r2 >= 1.0) discard;
		float half_depth = sqrt(1.0-r2);
		float start = max(0.0,mid-half_depth);
		float world_length = length(VERTEX)*ray_scale;
		float end = min(mid+half_depth,surface_depth(SCREEN_UV,INV_PROJECTION_MATRIX)/max(.001*world_length,-VERTEX.z*ray_scale));
		if (end <= start) discard;
		optical_scale = (end-start)*world_length*(state.w==2. ? 1.55 : 2.20)/min(radii.x,1.8*radii.y);
		// Even saturated noise cannot pass the final .003 alpha cutoff
		// below -log2(1-.003). Keep a small floating point margin.
		if (state.z*optical_scale*(1.-smoothstep(.52,1.,r2)) < .00430) discard;
		vec3 sample_point = ro + rd*mix(start,end,.24);
		height = center_height + sample_point.y*radii.y;
		if (height<=-0.08) discard;
		shell = mat3(VIEW_MATRIX) * normalize((ro+start*rd)/radii);
		q = shell.xy;
		contact = 1.0;
		// Two perpendicular coordinates on the visible cross-section
		// prevent the texture degenerating to stripes when viewed edge-on.
		vec3 up = normalize(cross(INV_VIEW_MATRIX[0].xyz,rd));
		vec3 right = cross(rd,up);
		domain = vec2(dot(sample_point,right),dot(sample_point,up))*.67;
		domain += vec2(.12,-.42)*age + vec2(state.x, 7.0*state.x);
		domain += .1*vec2(sample_point.x+sample_point.z,sample_point.y);
	} else {
		contact = smoothstep(0.0, softness, VERTEX.z+surface_depth(SCREEN_UV,INV_PROJECTION_MATRIX));
		if (height<=-0.08 || contact*state.z<0.003) discard;
	}
	vec2 flow = texture(turbulence, 0.7 * domain + vec2(0.12, -0.18) * age).gb - 0.5;
	vec2 p = domain + flow * (0.095 + 0.063 * age);
	vec4 field = texture(turbulence, p);
	vec4 fines = texture(turbulence, (rolling ? 4.3 : 2.83)*p - .13*age);
	float detail = fines.r;
	float density = (1.0 - r2) * 0.82 + (mix(field.r, detail, 0.22) - 0.54) * 1.83;
	if (rolling) {
		density += dot(field.gb - 0.5, vec2(0.72, 0.43)) + 0.02 - 0.09 * q.y;
	}
	float alpha = state.z * smoothstep(0.03, 0.68, density) * (1.0 - smoothstep(0.52, 1.0, r2));
	if (rolling) alpha = 1.-exp2(-alpha*optical_scale);
	alpha *= contact * smoothstep(-0.08, 0.14, height);
	if (alpha < 0.003) {
		discard;
	}
	// Pseudo normals from the same advected field. Shadowing and blast
	// illumination use the stage's real lights via the light pass below.
	NORMAL = normalize(shell + vec3(1.32 * (field.gb - 0.5), 0.));
	float grain = .82 + 1.01 * (detail - .5) + .4 * (field.a - .5) + .18 * q.y;
	grain = clamp(grain + .79 * (field.g - .5) + .37 * (fines.g - .5), .18, 1.35);
	float loft = smoothstep(.18,4.05,height+2.15*(field.r-.5));
	vec3 ash = mix(vec3(.084,.064,.047),vec3(.346,.312,.264),loft);
	if (rolling) grain *= .94-.41*smoothstep(.45,1.1,density);
	ALBEDO = ash * grain;
	EMISSION = ash*grain*.072;
	if (state.w == 0.0) {
		float h = (1.0 - 0.54 * age) * (1.35 + 3.4 * (field.r - 0.5)
			+ 0.71 * (detail - 0.5) - 0.36 * q.y) - r2 * 0.54;
		alpha *= smoothstep(0.1, 0.72, h);
		float core = smoothstep(0.45, 1.78, h);
		EMISSION = mix(vec3(1.8, 0.164, 0.008), vec3(8.0, 3.41, 0.61), core * core);
		ALBEDO *= 0.04;
	}
	ALPHA = alpha;
}

void light() {
	float wrap = clamp(0.36 + 0.39 * dot(NORMAL, LIGHT), 0.084, 0.62);
	DIFFUSE_LIGHT += ATTENUATION * LIGHT_COLOR * (wrap / PI);
}
