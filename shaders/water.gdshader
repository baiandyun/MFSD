// 无限水面：大平面 + 程序化波浪法线（无贴图）
// 用于 test_3d.tscn 的 Water 节点
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// ---- 颜色 ----
uniform vec3 deep_color : source_color = vec3(0.010, 0.075, 0.125);   // 远处深水
uniform vec3 shallow_color : source_color = vec3(0.055, 0.290, 0.400); // 近处浅水
uniform vec3 sky_color : source_color = vec3(0.600, 0.760, 0.920);     // 天空反射色
uniform vec3 sun_color : source_color = vec3(1.000, 0.955, 0.870);     // 太阳高光色

// 指向太阳的方向（世界空间，从水面指向太阳）
uniform vec3 sun_dir = vec3(0.35, 0.55, 0.30);

// ---- 波浪 ----
uniform float wave_speed : hint_range(0.0, 4.0) = 1.0;      // 整体流动速度
uniform float normal_strength : hint_range(0.0, 8.0) = 2.2; // 法线起伏强度
uniform float ripple_fade_start = 60.0;                     // 细浪开始淡出的距离
uniform float ripple_fade_end = 320.0;                      // 细浪完全消失的距离

// ---- 材质 ----
uniform float fresnel_power : hint_range(1.0, 12.0) = 5.0;
uniform float water_roughness : hint_range(0.0, 1.0) = 0.04;
uniform float sun_glint : hint_range(0.0, 8.0) = 1.6;
uniform float shallow_range = 260.0;   // 浅水色过渡到深水色的距离
uniform float water_alpha : hint_range(0.0, 1.0) = 0.55; // 俯视时能看穿多少
uniform float water_self_light : hint_range(0.0, 2.0) = 0.5; // 没有灯光时的自发光，用来显出波纹

// ---- 角色行走涟漪 ----
uniform float wake_strength : hint_range(0.0, 1.0) = 0.0; // 由角色脚本每帧写入（0=静止）
uniform float wake_frequency : hint_range(1.0, 20.0) = 7.0;
uniform float wake_speed : hint_range(0.0, 20.0) = 6.0;
uniform float wake_falloff : hint_range(0.02, 1.0) = 0.40;
uniform vec3 wake_color : source_color = vec3(0.55, 0.68, 0.85);

// 单层波：返回高度，并把斜率累加进 grad
float wave_layer(vec2 p, vec2 dir, float freq, float speed, float amp, float t, inout vec2 grad) {
	vec2 d = normalize(dir);
	float phase = dot(p, d) * freq + t * speed;
	grad += d * (amp * freq * cos(phase));
	return amp * sin(phase);
}

// 大浪：永远存在
void coarse_waves(vec2 p, float t, inout vec2 grad, inout float h) {
	h += wave_layer(p, vec2( 1.00,  0.30), 0.090, 0.80, 0.60, t, grad);
	h += wave_layer(p, vec2(-0.40,  1.00), 0.210, 1.10, 0.28, t, grad);
	h += wave_layer(p, vec2( 0.70, -0.70), 0.550, 1.70, 0.10, t, grad);
}

// 细浪：只保留在近处，远处淡出（防止闪烁走样）
void detail_waves(vec2 p, float t, float fade, inout vec2 grad, inout float h) {
	if (fade <= 0.001) {
		return;
	}
	h += wave_layer(p, vec2(-0.90, -0.30), 1.300, 2.60, 0.035 * fade, t, grad);
	h += wave_layer(p, vec2( 0.20,  0.95), 2.100, 3.30, 0.018 * fade, t, grad);
	h += wave_layer(p, vec2( 0.60, -0.80), 3.400, 4.40, 0.009 * fade, t, grad);
}

void fragment() {
	// 像素的世界坐标
	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float t = TIME * wave_speed;

	vec2 grad = vec2(0.0);
	float h = 0.0;
	coarse_waves(world_pos.xz, t, grad, h);

	float dist = length(world_pos - CAMERA_POSITION_WORLD);
	float ripple_fade = 1.0 - smoothstep(ripple_fade_start, ripple_fade_end, dist);
	detail_waves(world_pos.xz, t, ripple_fade, grad, h);

	// 由高度场斜率还原法线（世界空间 -> 视图空间）
	vec3 world_normal = normalize(vec3(-grad.x * normal_strength, 1.0, -grad.y * normal_strength));
	NORMAL = normalize((VIEW_MATRIX * vec4(world_normal, 0.0)).xyz);

	vec3 V = normalize(-VERTEX);
	float ndv = clamp(dot(NORMAL, V), 0.0, 1.0);
	float fresnel = pow(1.0 - ndv, fresnel_power);

	// 近处偏浅、远处偏深
	float shallow_mix = 1.0 - smoothstep(20.0, shallow_range, dist);
	vec3 body = mix(deep_color, shallow_color, shallow_mix);

	// 波峰稍微亮一点，增加体积感
	float crest = clamp(h * 0.6 + 0.5, 0.0, 1.0);
	body = mix(body, body * 1.5 + sky_color * 0.05, crest * 0.22);

	// 菲涅尔：平视时几乎全反射天空
	ALBEDO = mix(body, sky_color, fresnel * 0.85);
	ROUGHNESS = mix(water_roughness, 0.30, fresnel);
	METALLIC = 0.0;
	SPECULAR = 0.55;

	// 透明度：俯视时最透（能看见水底），掠射角时几乎不透明
	ALPHA = mix(water_alpha, 1.0, fresnel);

	// 太阳反光（直接当成自发光，保证有闪点）
	vec3 L = normalize((VIEW_MATRIX * vec4(normalize(sun_dir), 0.0)).xyz);
	vec3 H = normalize(L + V);
	float glint = pow(max(dot(NORMAL, H), 0.0), 380.0) * sun_glint * (0.35 + 0.65 * ripple_fade);
	// 角色行走时的涟漪：以摄像机为中心，一圈圈往外扩散
	float wake_dist = length(world_pos.xz - CAMERA_POSITION_WORLD.xz);
	float wake_ring = sin(wake_dist * wake_frequency - TIME * wake_speed) * 0.5 + 0.5;
	float wake = wake_ring * wake_ring * exp(-wake_dist * wake_falloff) * wake_strength;
	wake *= smoothstep(0.0, 1.2, wake_dist);

	// 自发光：夜里没有灯，靠它把水面的波纹显出来
	vec3 sheen = mix(body, sky_color, fresnel * 0.9);
	EMISSION = sheen * water_self_light * (0.55 + 0.65 * crest)
		+ sun_color * glint;
	// 行走涟漪暂时关闭（2026-11-17，效果待重新设计）
	// EMISSION += wake_color * wake * 1.1;
}
