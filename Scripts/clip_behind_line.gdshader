shader_type spatial;
render_mode blend_mix, cull_disabled, unshaded, depth_draw_opaque;

// 判定线之后的片元（世界 z > 0，即"时间已经过去"的那一段）直接丢弃。
// 长按 / 空域都用它来做"已经判过的部分不显示"，不需要每帧重建网格。
// far_z 之外（比轨道远端还远）的片元也丢掉：与编辑器演示视图一样，
// 长条只画到轨道尽头，不会穿出消失点。
uniform vec4 tint : source_color = vec4(0.7, 0.4, 0.7, 0.3);
uniform float far_z = -50.0;

void fragment() {
	float world_z = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).z;
	if (world_z > 0.0 || world_z < far_z) {
		discard;
	}
	ALBEDO = tint.rgb;
	ALPHA = tint.a;
}
