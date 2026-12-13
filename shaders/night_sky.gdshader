// 月圆晴空：夜空渐变 + 程序化星空 + 满月 + 体积云（两层：低层厚云 + 高层薄云）
shader_type sky;

// ---- 天空颜色 ----
uniform vec3 zenith_color : source_color = vec3(0.012, 0.022, 0.060);
uniform vec3 horizon_color : source_color = vec3(0.055, 0.090, 0.170);
uniform float horizon_softness : hint_range(0.2, 2.0) = 0.7;

// ---- 月亮 ----
uniform vec3 moon_dir = vec3(0.30, 0.42, -0.85);
uniform vec3 moon_color : source_color = vec3(1.0, 0.97, 0.90);
uniform float moon_radius : hint_range(0.005, 0.12) = 0.026;
uniform float moon_brightness : hint_range(0.0, 12.0) = 0.9;
uniform float moon_glow : hint_range(0.0, 4.0) = 0.45;
uniform float crater_strength : hint_range(0.0, 1.0) = 0.6;

// ---- 星星 ----
uniform float star_brightness : hint_range(0.0, 4.0) = 1.2;
uniform float star_density : hint_range(0.0, 0.3) = 0.05;
uniform float star_twinkle : hint_range(0.0, 1.0) = 0.25;
uniform float star_fade_height = 0.10;

// ---- 低层厚云（体积） ----
uniform bool cloud_enabled = true;
uniform float cloud_bottom = 900.0;
uniform float cloud_top = 1900.0;
uniform float cloud_coverage : hint_range(0.0, 1.0) = 0.40;
uniform float cloud_density : hint_range(0.0, 2.0) = 0.75;
uniform float cloud_scale : hint_range(0.0002, 0.01) = 0.0016;
uniform int cloud_steps : hint_range(8, 64) = 44;
uniform vec3 cloud_color : source_color = vec3(0.26, 0.30, 0.38);
uniform vec3 cloud_shadow_color : source_color = vec3(0.045, 0.058, 0.095);
uniform float cloud_wind_speed = 0.0;
uniform float cloud_light_power : hint_range(0.0, 8.0) = 1.2;

// ---- 高层薄云 ----
uniform bool cirrus_enabled = false;
uniform float cirrus_height = 3200.0;
uniform float cirrus_coverage : hint_range(0.0, 1.0) = 0.45;
uniform float cirrus_strength : hint_range(0.0, 1.0) = 0.22;
uniform vec3 cirrus_color : source_color = vec3(0.52, 0.60, 0.76);

// ---- 灵质：高空里一团一团的发光雾团（体积采样，有真实高度差和视差） ----
uniform bool spirit_enabled = true;
uniform vec3 spirit_color : source_color = vec3(0.42, 0.62, 0.95);      // 雾团主体
uniform vec3 spirit_edge_color : source_color = vec3(0.78, 0.90, 1.00); // 亮部
uniform float spirit_coverage : hint_range(0.0, 1.0) = 0.18;   // 团块数量
uniform float spirit_brightness : hint_range(0.0, 3.0) = 0.45;
uniform float spirit_scale : hint_range(0.2, 3.0) = 1.4;       // 团块大小
uniform float spirit_bottom = 3400.0;   // 雾团层的底
uniform float spirit_top = 6200.0;      // 雾团层的顶
uniform int spirit_steps : hint_range(4, 24) = 12;


float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float hash13(vec3 p3) {
	p3 = fract(p3 * 0.1031);
	p3 += dot(p3, p3.zyx + 31.32);
	return fract((p3.x + p3.y) * p3.z);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float noise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float n000 = hash13(i);
	float n100 = hash13(i + vec3(1.0, 0.0, 0.0));
	float n010 = hash13(i + vec3(0.0, 1.0, 0.0));
	float n110 = hash13(i + vec3(1.0, 1.0, 0.0));
	float n001 = hash13(i + vec3(0.0, 0.0, 1.0));
	float n101 = hash13(i + vec3(1.0, 0.0, 1.0));
	float n011 = hash13(i + vec3(0.0, 1.0, 1.0));
	float n111 = hash13(i + vec3(1.0, 1.0, 1.0));
	return mix(
		mix(mix(n000, n100, f.x), mix(n010, n110, f.x), f.y),
		mix(mix(n001, n101, f.x), mix(n011, n111, f.x), f.y),
		f.z);
}

float fbm3(vec3 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * noise3(p);
		p = p * 2.03 + vec3(19.1, 7.3, 13.7);
		a *= 0.5;
	}
	return v / 0.875;
}

float fbm3_cheap(vec3 p) {
	float v = 0.0;
	float a = 0.66;
	for (int i = 0; i < 2; i++) {
		v += a * noise3(p);
		p = p * 2.11 + vec3(11.4, 3.7, 21.3);
		a *= 0.5;
	}
	return v / 0.99;
}

float fbm2(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * value_noise(p);
		p = p * 2.02 + vec2(13.1, 7.7);
		a *= 0.5;
	}
	return v / 0.9375;
}

// 灵质：域扭曲的 2D 噪声，薄纱 + 等值线亮丝
// 灵质密度：世界空间里的团块，沿真实高度分布 → 有高度差、也有视差
float spirit_shape(vec3 p) {
	vec3 q = p * (0.00030 * spirit_scale);
	float w = noise3(q * 0.7);
	float n = fbm3_cheap(q + vec3(w * 0.8));
	float threshold = 0.70 - spirit_coverage * 0.20;
	return smoothstep(threshold, threshold + 0.14, n);
}

// 低层云密度：0 = 空气，1 = 实心云
float cloud_shape(vec3 p) {
	vec3 wind = vec3(TIME * 9.0 * cloud_wind_speed, 0.0, TIME * 3.5 * cloud_wind_speed);
	vec3 q = (p + wind) * cloud_scale;

	float base = fbm3(q);
	// 细节侵蚀：把云团边缘咬碎一点，增加体积感
	base -= noise3(q * 4.3) * 0.09;
	// 大尺度切分：只有超过阈值的地方才长云，形成一块块结构
	float threshold = 1.0 - cloud_coverage;
	float c = smoothstep(threshold, threshold + 0.18, base);

	// 垂直轮廓：底部和顶部都收边，云看起来有厚度
	float h = clamp((p.y - cloud_bottom) / max(cloud_top - cloud_bottom, 1.0), 0.0, 1.0);
	float profile = smoothstep(0.0, 0.20, h) * (1.0 - smoothstep(0.72, 1.0, h));

	return c * profile;
}

bool ray_slab(float oy, float dy, float y0, float y1, out float t0, out float t1) {	if (abs(dy) < 0.00001) {
		if (oy < y0 || oy > y1) {
			return false;
		}
		t0 = 0.0;
		t1 = 12000.0;
		return true;
	}
	float ta = (y0 - oy) / dy;
	float tb = (y1 - oy) / dy;
	t0 = max(min(ta, tb), 0.0);
	t1 = max(ta, tb);
	return t1 > t0;
}

float star_layer(vec3 dir, float scale, float density) {
	float lon = atan(dir.z, dir.x);
	float lat = asin(clamp(dir.y, -1.0, 1.0));
	vec2 uv = vec2(lon, lat) * scale;
	vec2 cell = floor(uv);
	vec2 f = fract(uv);

	float rnd = hash21(cell);
	if (rnd > density) {
		return 0.0;
	}

	vec2 star_pos = vec2(hash21(cell + vec2(3.7, 0.0)), hash21(cell + vec2(8.1, 0.0)));
	float dist = length(f - star_pos);
	float bright = pow(hash21(cell + vec2(1.3, 0.0)), 4.0);
	float twinkle = 1.0 - star_twinkle * 0.5 * (1.0 - sin(TIME * (1.0 + rnd * 3.0) + rnd * 30.0));

	return smoothstep(0.09, 0.0, dist) * bright * twinkle;
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	vec3 moon_direction = normalize(moon_dir);

	// ---- 天空渐变 ----
	float height = clamp(dir.y, 0.0, 1.0);
	vec3 color = mix(horizon_color, zenith_color, pow(height, horizon_softness));

	if (dir.y < 0.0) {
		color = mix(horizon_color, horizon_color * 0.30, clamp(-dir.y * 3.0, 0.0, 1.0));
	}

	// ---- 星星 ----
	float star_visible = smoothstep(0.0, star_fade_height, dir.y);
	float stars = star_layer(dir, 24.0, star_density) + star_layer(dir, 48.0, star_density * 0.8) * 0.45;
	color += vec3(0.85, 0.90, 1.0) * stars * star_brightness * star_visible;

	// ---- 月亮 ----
	float cos_angle = dot(dir, moon_direction);
	float angle = acos(clamp(cos_angle, -1.0, 1.0));

	vec3 ref_up = abs(moon_direction.y) > 0.99 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
	vec3 tangent = normalize(cross(ref_up, moon_direction));
	vec3 bitangent = cross(moon_direction, tangent);
	vec2 moon_pos = vec2(dot(dir, tangent), dot(dir, bitangent)) / moon_radius;

	float edge = fwidth(angle) * 1.5;
	float disc = smoothstep(moon_radius, moon_radius - edge, angle);
	float inside = smoothstep(1.0, 0.92, length(moon_pos));

	float mottle = value_noise(moon_pos * 2.6) * 0.6 + value_noise(moon_pos * 6.0) * 0.4;
	float limb = sqrt(max(0.0, 1.0 - dot(moon_pos, moon_pos) * 0.65));
	float surface = mix(1.0, 0.72 + mottle * 0.28, crater_strength) * limb;

	vec3 moon_shade = moon_color * surface * moon_brightness;
	color = mix(color, moon_shade, disc * inside);

	float m = max(cos_angle, 0.0);
	float halo = pow(m, 700.0) * 0.55 + pow(m, 40.0) * 0.06;
	color += moon_color * halo * moon_glow;

	// 生成环境贴图时不做体积步进（太贵），直接用基础天空
	if (!AT_CUBEMAP_PASS) {

	// ---- 高层薄云（解析求交，很便宜） ----
	if (cirrus_enabled && dir.y > 0.01) {
		// 用「投影到高度 1 的平面」代替真实求交：坐标有界，远处不会因精度爆炸出条纹
		vec2 g = dir.xz / dir.y;
		vec2 p = clamp(g, -40.0, 40.0) * 0.55;
		vec3 wind = vec3(TIME * 0.010 * cloud_wind_speed, TIME * 0.004 * cloud_wind_speed, 0.0);
		// 拉伸成丝缕状
		vec2 q = vec2(p.x * 2.4 + wind.x, p.y * 0.9 + wind.y);
		float n = value_noise(q * 1.2) * 0.55 + value_noise(q * 3.1) * 0.30 + value_noise(q * 7.0) * 0.15;
		float a = smoothstep(1.0 - cirrus_coverage, 1.0, n);
		a *= cirrus_strength * smoothstep(0.06, 0.45, dir.y);
		a *= smoothstep(40.0, 28.0, length(g));  // 靠近截断边界时淡出
		color = mix(color, cirrus_color, a);
	}

	// ---- 灵质：沿视线穿过高空的雾团层（加法发光，在云后面） ----
	if (spirit_enabled && dir.y > 0.0) {
		float s0 = 0.0;
		float s1 = 0.0;
		if (ray_slab(POSITION.y, dir.y, spirit_bottom, spirit_top, s0, s1)) {
			s1 = min(s1, 90000.0);
			float dt = min((s1 - s0) / float(spirit_steps), 2500.0);
			float jitter = hash13(dir * 191.0);
			float toward = pow(max(dot(dir, moon_direction), 0.0), 2.0);
			vec3 acc = vec3(0.0);

			for (int i = 0; i < spirit_steps; i++) {
				float t = s0 + (float(i) + jitter) * dt;
				if (t > s1) {
					break;
				}
				vec3 p = POSITION + dir * t;
				float d = spirit_shape(p);
				if (d > 0.005) {
					// 越靠近这一层的中段越浓，上下都有落差
					float h = clamp((p.y - spirit_bottom) / max(spirit_top - spirit_bottom, 1.0), 0.0, 1.0);
					float layer_w = smoothstep(0.0, 0.12, h) * (1.0 - smoothstep(0.55, 1.0, h));
					float glow = (0.30 + 0.70 * toward) * layer_w;
					vec3 tint = mix(spirit_color, spirit_edge_color, clamp(d * 1.2, 0.0, 1.0));
					acc += tint * (d * glow * dt * 0.00045);
				}
			}

			// 地平线附近步进太稀，压暗避免噪点
			float horizon_guard = smoothstep(0.06, 0.40, dir.y);
			color += clamp(acc, 0.0, 1.2) * spirit_brightness * horizon_guard;
		}
	}

	// ---- 低层体积云：沿视线步进 ----
	if (cloud_enabled && dir.y > 0.0) {
		float t0 = 0.0;
		float t1 = 0.0;
		if (ray_slab(POSITION.y, dir.y, cloud_bottom, cloud_top, t0, t1)) {
			t1 = min(t1, 12000.0);

			int steps = cloud_steps;
			float dt = (t1 - t0) / float(steps);
			float jitter = hash13(dir * 437.0 + vec3(TIME * 0.37));
			float transmittance = 1.0;
			vec3 scattered = vec3(0.0);

			for (int i = 0; i < steps; i++) {
				float t = t0 + (float(i) + jitter) * dt;
				if (t > t1) {
					break;
				}
				vec3 p = POSITION + dir * t;
				float density = cloud_shape(p);

				if (density > 0.001) {
					// 朝月亮方向再采一次，做自阴影
					float shadow = fbm3_cheap((p + moon_direction * 140.0) * cloud_scale);
					float lit = exp(-shadow * cloud_light_power);

					// 相位：逆光时边缘更亮
					float phase = pow(max(dot(dir, moon_direction), 0.0), 8.0);
					vec3 cloud_light = cloud_color * (0.25 + 0.75 * lit) + moon_color * phase * 0.5;
					vec3 sample_color = mix(cloud_shadow_color, cloud_light, lit);

					// 消光
					float sigma = density * cloud_density * 0.012;
					float step_atten = exp(-sigma * dt);
					scattered += transmittance * (1.0 - step_atten) * sample_color;
					transmittance *= step_atten;

					if (transmittance < 0.02) {
						break;
					}
				}
			}

			color = color * transmittance + scattered;
		}
	}

	}
	COLOR = color;
}
