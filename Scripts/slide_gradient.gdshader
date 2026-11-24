shader_type spatial;
// unshaded：滑键的透明度渐变要直接体现在最终颜色上。
// 受光材质会被环境光推到 HDR 过曝，渐变就只剩极小的亮度差。
render_mode blend_mix, unshaded;

// 滑键的渐变透明度：
//  * 指向滑动方向的一端（楔形的厚端）完全不透明；
//  * 越往另一端越透明，而且是淡出式：靠近厚端透明度升得快，尾端趋于平缓；
//  * 尾端透明度为 0.25，比空域 / 禁区的填充更透明。
// head_sign = +1 表示厚端在 +x（右滑），-1 表示厚端在 -x（左滑）。
// 滑键不画边线：这里只改填充透明度。
uniform vec4 tint : source_color = vec4(1.0, 0.86, 0.25, 1.0);
uniform float tail_alpha = 0.25;
uniform float head_sign = 1.0;
// 淡出曲线：1 - (1 - t)^FADE_POWER，越大越集中在靠近厚端的一段
const float FADE_POWER = 3.0;

varying float local_x;

void vertex() {
	local_x = VERTEX.x;
}

void fragment() {
	float t = clamp(0.5 - head_sign * local_x, 0.0, 1.0);
	float fade = 1.0 - pow(1.0 - t, FADE_POWER);
	ALBEDO = tint.rgb;
	ALPHA = mix(tint.a, tail_alpha, fade);
}
