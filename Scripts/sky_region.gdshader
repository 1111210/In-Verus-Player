shader_type spatial;
render_mode blend_mix, cull_disabled, unshaded, depth_draw_opaque;

// 空域与禁区飘带：按世界 z 裁剪远近端，并按顶点色记录的时间裁掉已判过的部分。
// tint、far_z、near_z 由同类物件共享的材质提供，now_norm 按物件写入实例参数。
instance uniform float now_norm = -1.0;
uniform vec4 tint : source_color = vec4(0.7, 0.5, 1.0, 0.3);
// 远端裁剪阈值：轨道最远端（物件出现的位置）
uniform float far_z = -45.0;
// 近端裁剪阈值。脚本写入之前用 3.0 兜底：比镜头还靠后，等于不裁。
uniform float near_z = 3.0;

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
	if (COLOR.b > 0.5) {
		ALPHA = 1.0;
	} else {
		ALPHA = tint.a;
	}
}
