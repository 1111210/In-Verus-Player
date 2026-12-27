shader_type spatial;
render_mode blend_mix, cull_disabled, unshaded, depth_draw_opaque;

// 长按身体中心。远近端裁剪与 clip_behind_line 一致；
// 颜色由每个身体分片的实例参数给出，所有长按因此可以共用同一份材质。
instance uniform vec4 center_tint : source_color = vec4(0.92941177, 0.9607843, 1, 0.5);
// 远端裁剪阈值：轨道最远端（物件出现的位置）
uniform float far_z = -45.0;
// 近端裁剪阈值。脚本写入之前用 3.0 兜底：比镜头还靠后，等于不裁。
uniform float near_z = 3.0;

void fragment() {
	float world_z = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).z;
	if (world_z < far_z || world_z > near_z) {
		discard;
	}
	ALBEDO = center_tint.rgb;
	ALPHA = center_tint.a;
}
