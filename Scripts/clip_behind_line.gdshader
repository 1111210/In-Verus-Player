shader_type spatial;
render_mode blend_mix, cull_disabled, unshaded, depth_draw_opaque;

// 按两端裁剪长条几何：
//  * 远端：比轨道尽头更远的片元丢掉，长条不会穿出消失点；
//  * 近端：比"画面下边界所在的 z"更靠近镜头的片元丢掉 ——
//  这一段一定在画面之外，没有画的必要。
//  near_z 由各物件按自己所在的平面高度写入。
//
// 连续物件的已判定部分按**时间**裁剪：
//  * 反向流速的物件可能位于判定线靠近镜头的一侧；
//  * 迟按窗口内的物件可以越过判定线。
// 各物件把当前时刻写入 now_norm，顶点色编码该顶点的采样时刻；
// 着色器丢弃 now_norm 之前已经过去的片元。
//
// 空域 / 禁区另外把 B 通道当作"边线"标记（draw_edges 打开时生效）：
// 被标记的片元按不透明画，颜色仍取 tint 的 RGB，用来勾出飘带的左右边界。
uniform vec4 tint : source_color = vec4(0.7, 0.4, 0.7, 0.3);
// 远端裁剪阈值：轨道最远端（物件出现的位置）
uniform float far_z = -45.0;
// 近端裁剪阈值。脚本写入之前用 3.0 兜底：比镜头还靠后，等于不裁。
uniform float near_z = 3.0;
// 按顶点时刻裁剪：顶点色 R = 高 8 位、G = 低 8 位。
// < 0 = 不做时间裁剪。
uniform float now_norm = -1.0;
// 顶点色 B > 0.5 的片元是否按不透明边线绘制
uniform bool draw_edges = false;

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
	if (draw_edges && COLOR.b > 0.5) {
		ALPHA = 1.0;
	} else {
		ALPHA = tint.a;
	}
}
