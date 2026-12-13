shader_type canvas_item;
render_mode unshaded;

// 对话框底衬。形状：白线以上是一段斜坡，白线以下是一整块平的。
//
//   y=432  (下 2/5 的上沿)   alpha 0                 ← 颜色从这里开始出现
//   y=480  (白线)            alpha strength          ← 最浓
//   y=720  (屏幕底)          alpha strength*bottom_alpha
//
// bottom_alpha = 1.0 时白线以下是**平的**（不衰减）；调小才是渐变。
//
// 为什么不用 GradientTexture2D：竖向渐变贴图能做，但横向的降饱和 / 收边
// 贴图做不出来，得算。
//
// 控件假设：rect 顶边 = 颜色最早出现的位置，底边 = 屏幕底边。
// UV.y: 0 = 区顶，1 = 屏幕底  |  UV.x: 0 = 左边缘，1 = 右边缘

// 基调。深蓝。
uniform vec4 tint : source_color = vec4(0.12, 0.19, 0.42, 1.0);
// 白线处的不透明度（整片蓝色的总闸）
uniform float strength : hint_range(0.0, 1.0) = 0.82;
// 屏幕最下沿是峰值的多少倍。**1.0 = 白线以下一整块平的**，< 1 才会往下淡
uniform float bottom_alpha : hint_range(0.0, 1.0) = 1.0;
// 「拐点」位置 = (白线 y - 区顶 y) / 区高。
// 现在 = (480 - 432) / 288。**挪了白线就要跟着改这个。**
uniform float peak : hint_range(0.01, 0.99) = 0.166667;
// 左右边缘的淡出带宽度。**0 = 完全不淡出**（蓝色一路铺到屏幕两边）
uniform float edge_fade : hint_range(0.0, 0.5) = 0.0;
// 最边缘处保留多少不透明度（1 = 不降）
uniform float edge_alpha : hint_range(0.0, 1.0) = 1.0;
// 最边缘处保留多少饱和度（1 = 不降）
uniform float edge_sat : hint_range(0.0, 1.0) = 1.0;

float luma(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }

void fragment() {
	// 到最近一条竖边的距离，归一化到 0~1 —— 1 = 已经进到「中间区」了。
	// edge_fade = 0 时整片都算中间区，也就是完全不做横向处理。
	float ex = 1.0;
	if (edge_fade > 0.0001) {
		ex = smoothstep(0.0, 1.0, clamp(min(UV.x, 1.0 - UV.x) / edge_fade, 0.0, 1.0));
	}

	// 纵向：白线以上从 0 爬到峰；白线以下由 bottom_alpha 决定是平还是淡
	float v;
	if (UV.y < peak) {
		v = smoothstep(0.0, 1.0, UV.y / peak);
	} else {
		float d = (UV.y - peak) / (1.0 - peak);
		v = mix(1.0, bottom_alpha, smoothstep(0.0, 1.0, d));
	}

	// 饱和度：越靠左右边缘越低（往灰度靠）
	float s = mix(edge_sat, 1.0, ex);
	vec3 rgb = mix(vec3(luma(tint.rgb)), tint.rgb, s);

	// 不透明度：纵向形状 × 左右边缘再收一点
	float a = strength * v * mix(edge_alpha, 1.0, ex);

	COLOR = vec4(rgb, a * tint.a);
}
