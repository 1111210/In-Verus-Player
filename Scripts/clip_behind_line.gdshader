shader_type spatial;
render_mode blend_mix, cull_disabled, unshaded, depth_draw_opaque;

// 按两端裁剪长条几何：
//   * 远端：比轨道尽头更远（世界 z < far_z）的片元丢掉，长条不会穿出消失点；
//   * 近端：比"画面下边界所在的 z"更靠近镜头（世界 z > near_z）的片元丢掉 ——
//     这一段一定在画面之外（甚至已经跑到镜头后面），没有画的必要。
//     near_z 由各物件按自己所在的平面高度写入（见 GameMain.near_clip_z）。
//
// 这里**不再**按判定线（世界 z > 0）裁剪：那是几何位置而不是时间 ——
//   * 反向流速的物件会被推到判定线靠近镜头的一侧（z > 0），按 z 裁会整段消失；
//   * 迟按窗口内的物件本来就会越过判定线，按 z 裁会提前消失。
// "已经判过的部分不显示"改由各物件按**时间**在 CPU 侧裁剪（见 arc_note.gd /
// hold_note.gd 的 z 范围计算）：飘带（空域/禁区）把每个顶点的采样时刻编码在
// 顶点色里，这里按 now_norm 丢掉"时间已经过去"的片元。
uniform vec4 tint : source_color = vec4(0.7, 0.4, 0.7, 0.3);
uniform float far_z = -50.0;
// 近端裁剪阈值（世界 z）。脚本写入之前用 3.0 兜底：比镜头还靠后，等于不裁。
uniform float near_z = 3.0;
// 按顶点时刻裁剪：顶点色 R = 高 8 位、G = 低 8 位（0..1 = 物件时长内的归一化时刻）。
// < 0 = 不做时间裁剪（长按的分片没有顶点色，值也不写）。
uniform float now_norm = -1.0;

void fragment() {
	float world_z = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).z;
	if (world_z < far_z || world_z > near_z) {
		discard;
	}
	if (now_norm >= 0.0) {
		float code = COLOR.r * 255.0 * 256.0 + COLOR.g * 255.0;
		if (code / 65535.0 < now_norm) {
			discard;
		}
	}
	ALBEDO = tint.rgb;
	ALPHA = tint.a;
}
