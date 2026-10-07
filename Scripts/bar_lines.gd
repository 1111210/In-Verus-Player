class_name BarLines
extends MeshInstance3D

## 小节线：与编辑器演示视图一致 —— 画在 6K 平面上、按**默认（1 倍）速度映射**
## 定位，只画「判定线 → 轨道远端」之间的那一段（越过判定线的部分不画）。
##
## 网格按需重建：可视窗口里那一组小节线发生变化（有线从远端进入、有线越过
## 判定线离开）时才重建；其余时间整块网格随歌曲时间刚性平移。

# 轨道远端到判定线的滚动毫秒（= 屏幕上一整条轨道的长度）
var span_ms: float = 1250.0
# 轨道远端对应的 z（负数，物件从那里出现）
var spawn_z: float = -50.0
# 小节线用的速度组（null / 恒等组 = 与编辑器演示视图一致，按时间差映射）
var scroll_group: SpeedGroup = null

var timing: TimingMap = null

# 轨道横向范围与线条粗细
var lane_left: float = -3.6
var lane_right: float = 3.6
var line_y: float = 0.002
var line_depth: float = 0.05

var _mesh_ref_time: float = INF
var _built_times: PackedFloat64Array = PackedFloat64Array()
var _segment_index: int = -1
# 网格重建次数（诊断用：确认"按需重建"确实生效）
var rebuild_count: int = 0


func _ready() -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.30, 0.31, 0.37, 1.0)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	material_override = mat


func _scroll_ms(from_sec: float, to_sec: float) -> float:
	var group := scroll_group
	if group == null or group.is_identity():
		return (to_sec - from_sec) * 1000.0
	return group.scroll_ms(from_sec, to_sec)


func _z_from_distance(distance_ms: float) -> float:
	return spawn_z * distance_ms / maxf(1.0, span_ms)


func _is_identity() -> bool:
	return scroll_group == null or scroll_group.is_identity()


func _process(_delta: float) -> void:
	if timing == null:
		return
	var now: float = get_parent().song_position_sec
	var index := 0 if scroll_group == null else scroll_group.segment_index_at(now)

	# 恒等组：可视窗口就是 [now, now + span]（秒），可以直接取窗口内的小节线；
	# 非恒等组：窗口端点要反解积分，这里退化为"每帧重建 + 按距离过滤"（仍然正确，只是更勤快）。
	var lead_sec := span_ms / 1000.0
	var visible_times := timing.bar_lines_between(now, now + lead_sec)
	var need_rebuild := (
		not _is_identity()
		or index != _segment_index
		or _mesh_ref_time > now
		or not _same_times(visible_times)
	)
	if need_rebuild:
		_rebuild(now, visible_times)
		_segment_index = index

	# 参考网格不动，节点按「参考时刻 -> 当前时刻」滚过的距离平移
	position.z = _z_from_distance(_scroll_ms(now, _mesh_ref_time))


func _same_times(other: PackedFloat64Array) -> bool:
	if other.size() != _built_times.size():
		return false
	for i in other.size():
		if absf(other[i] - _built_times[i]) > 1e-9:
			return false
	return true


func _rebuild(reference_time: float, times: PackedFloat64Array) -> void:
	rebuild_count += 1
	_mesh_ref_time = reference_time
	_built_times = times.duplicate()
	var half_depth := line_depth * 0.5
	var surface_tool := SurfaceTool.new()
	surface_tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var drawn := 0
	for t in times:
		var distance := _scroll_ms(reference_time, t)
		# 只画判定线到轨道远端之间：越过判定线的（distance < 0）与还在
		# 轨道之外的（distance > span）都不画
		if distance < 0.0 or distance > span_ms:
			continue
		var z: float = _z_from_distance(distance)
		var z0 := z - half_depth
		var z1 := z + half_depth
		surface_tool.add_vertex(Vector3(lane_left, line_y, z0))
		surface_tool.add_vertex(Vector3(lane_right, line_y, z0))
		surface_tool.add_vertex(Vector3(lane_left, line_y, z1))
		surface_tool.add_vertex(Vector3(lane_left, line_y, z1))
		surface_tool.add_vertex(Vector3(lane_right, line_y, z0))
		surface_tool.add_vertex(Vector3(lane_right, line_y, z1))
		drawn += 1
	if drawn == 0:
		mesh = null
	else:
		surface_tool.generate_normals()
		mesh = surface_tool.commit()
	position.z = 0.0


func visible_line_count() -> int:
	return _built_times.size()
