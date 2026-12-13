shader_type canvas_item;
// 全屏遮罩：从四角向中间渐黑 / 渐白。由 scripts/zone_rule.gd 驱动两个 amount。

uniform float dark_amount : hint_range(0.0, 1.0) = 0.0;
uniform float white_amount : hint_range(0.0, 1.0) = 0.0;

// amount 越大，中间透明的「洞」越小、边缘越硬；四角（r=1）最先变实。
// 早期整体偏透明（×0.35 起步），到满值时才是实心。
float corner_mask(float amount, vec2 uv) {
	vec2 c = (uv - 0.5) * 2.0;
	float r = length(c) / 1.41421356;
	float hole = 1.0 - amount * 1.05;
	float feather = mix(0.55, 0.002, amount * amount);
	return smoothstep(hole, hole + feather, r) * mix(0.35, 1.0, amount);
}

void fragment() {
	float a_dark = corner_mask(dark_amount, UV);
	float a_white = corner_mask(white_amount, UV);

	vec3 tint = vec3(0.0);
	float a = a_dark;
	if (a_white > a) {
		a = a_white;
		tint = vec3(1.0);
	}

	COLOR = vec4(tint, a);
}
