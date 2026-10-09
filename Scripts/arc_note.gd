# arc_note.gd
class_name ArcNote
extends Node3D

## 空域（判定线之上的飘带区域）。判定用 ArcJudge：每半拍一个判定区间，
## "保持"状态 = 鼠标停在区域左右边界之内。区间到点即判，只剩两档：
##   区间内保持 ≥30% 且 区间内离开总时长 ≤200ms -> Exact+，否则 Break。
## 与长按不同：没有开头点击判定，也**不做延后判定**（离开时长只在区间内部统计）。
##
## 禁区物件（ForbiddenNote）直接继承本类：判定完全一致，只是把"保持"取反
## （鼠标在区域外才算保持），并换成红色系的贴图与配色。

const CLIP_SHADER: Shader = preload("res://Scripts/clip_behind_line.gdshader")

@onready var mesh_instance = $RegionMesh

# 所属速度组（由 GameMain 传入；null = 默认组）
var speed_group: SpeedGroup = null

# Arc 自身的属性
var start_time: float
var end_time: float
var key_points: Array # [ [时间点, 左边界, 右边界,插值], ... ]

# 判定：区间到点即判（见 Scripts/arc_judge.gd），状态源 = 鼠标/取反后的保持状态
var judge: ArcJudge = null
var _state: StateTimeline = null
var _finished: bool = false

# 画面上"安全 / 危险"两种颜色（空域：在区域内 = 安全；禁区反过来）
var color_safe := Color(0.7, 0.5, 1.0, 0.5)
var color_danger := Color(0.7, 0.5, 1.0, 0.5)
# 本物件所在图层（见 GameMain 的 LAYER_* 常量，与编辑器图层顺序一致）
var note_layer: int = -1

# 持续型物件的显示规则：**时间已经过去的部分不显示**（与编辑器演示视图一致）。
# 做法：网格**一次建好**覆盖整条飘带，顶点色里编码该顶点的采样时刻
# （0..1 归一化到 [start, end]，R = 高 8 位、G = 低 8 位）；每帧只做两件事 ——
#   1) 整块网格沿 z 刚性平移（z 映射对参考时刻是平移，精确，见 bar_lines.gd 同理）；
#   2) 把"当前时刻"写进材质的 now_norm，着色器按顶点时刻丢掉已经过去的那一段。
# 这样既不必每帧重建网格（省掉 SurfaceTool + 网格上传），
# 也不会依赖世界 z 来判断"过没过"（反向流速时过去的一段在另一侧）。
var _mesh_ref_time: float = INF
# 归一化用：整条飘带的时长（顶点色编码 / 着色器解码都用它）
var _mesh_span: float = 1.0
# 已经写进材质的近端裁剪阈值（世界 z）；窗口尺寸变化时才重写
var _clip_near_z: float = -INF
# 隔帧计算的相位（远处物件不必每帧都重算位置/可见性，见 GameMain.view_due）
var _view_phase: int = 0
# 预计算的活跃窗口 [起, 止]：窗口之外本物件完全不参与逐帧循环（见 VisibleWindow）
var _active_window: Vector2 = Vector2(-INF, INF)


func _ready():
	var game = get_parent()
	_view_phase = game.view_phase()
	# 近端用 max(now, start)（"已经过去的部分不显示"），与 _process 里的判据一致
	_active_window = game.schedule_activation(self, start_time, end_time, game.SKY_PLANE_Y)
	# 材质只建一次：重建网格时不会丢掉当前的高亮颜色状态。
	# 着色器里丢掉世界 z > 0 的片元 = 只画"还没判到"的那一段：
	# 判定线之后的（时间已经过去的）部分不显示，也不需要每帧重建网格。
	var mat := ShaderMaterial.new()
	mat.shader = CLIP_SHADER
	mat.set_shader_parameter("tint", color_safe)
	mat.set_shader_parameter("far_z", float(get_parent().NOTE_SPAWN_Z))
	if note_layer < 0:
		note_layer = game.LAYER_REGION           # 默认：空域层（禁区在子类里改成禁区层）
	mat.render_priority = game.layer_priority(note_layer)
	if is_instance_valid(mesh_instance):
		mesh_instance.material_override = mat
	_update_near_clip(game)              # 整条飘带都在空域平面上
	if is_instance_valid(mesh_instance):
		(mesh_instance.material_override as ShaderMaterial).set_shader_parameter("now_norm", -1.0)
	_build_mesh()                        # 网格只在这里建一次
	_state = StateTimeline.new()
	if game.is_autoplay():
		_state.record(start_time, true)      # 自动播放：一直视为"保持"
	if judge == null:
		judge = ArcJudge.new()        # 空域用基类；禁区在子类里先装好 ForbiddenJudge
	judge.setup(game.judgement_intervals(start_time, end_time))


func _process(_delta):
	var game = get_parent()
	var current_time: float = game.song_position_sec
	# 活跃窗口走完就彻底停掉（区间判定已经在窗口里收尾）
	if current_time > _active_window.y:
		set_process(false)
		return

	# 可见性优先：整条飘带的 z 范围与可视范围不相交就直接跳过（省掉重建与判定渲染开销）。
	# z 范围用"当前时刻 -> 结束"这一段算，因为时间过去的部分本来就不显示。
	# 可见时每帧算；远在轨道之外时隔帧算（判定逻辑不受影响，仍然每帧跑）。
	if game.view_due(visible, _view_phase):
		# 还没显示的那一段 = [max(now, start), end]；中段折点（流速反向处）可能比
		# 两端更靠近/更远离判定线，必须一起算，否则会被误判成不可见（见 z_range_of_samples）
		var z_range: Vector2 = game.z_range_of_samples(maxf(current_time, start_time),
			end_time, speed_group)
		visible = game.in_view(z_range.x, z_range.y, game.SKY_PLANE_Y)
	if visible:
		_update_clip(game, current_time)

	# --- 判定：状态源 = 鼠标是否停在区域左右边界之内（禁区由专属判定器取反）---
	# 状态跳变已经在 on_mouse_segment() 里写入（带帧内插值），这里只负责推进判定。
	var cursor_x: float = game.sky_cursor.position.x
	var inside := _is_inside(cursor_x, current_time)
	var popup_position := Vector3(cursor_x, game.SKY_PLANE_Y + 0.35, -0.5)
	for entry in judge.step(current_time, _state):
		game.add_interval_score(entry[1], popup_position)
	if game.is_autoplay():
		change_mesh_color(color_safe)        # 自动播放恒为"安全"配色
	elif current_time < start_time:
		# 还没到判定线：不参与判定，用"接近中"的配色（禁区一律安全色，
		# 见 ForbiddenNote._approach_color；空域仍按鼠标是否在区域内）
		change_mesh_color(_approach_color(inside))
	else:
		change_mesh_color(color_danger if judge.danger_state(inside) else color_safe)

	# 判定结束（整条飘带都过了判定线）：收尾剩余区间并回收
	if not _finished and current_time >= end_time:
		_finished = true
		for entry in judge.finish(current_time, _state):
			game.add_interval_score(entry[1], popup_position)
		queue_free()
		return

## ------------------------------------------------------------------ 判定器接口
## 主程序每帧把"这一帧的鼠标线段"送过来：帧首（t0, x0）-> 帧末（t1, x1）。
## 线段内鼠标位置与飘带左右边界都按线性处理，解出**精确的进入 / 离开时刻**再写进
## 状态时间线 —— 鼠标在帧中间穿过边界线也能算准，不受帧率影响。
## game.mouse_interpolation = false 时退回"每帧采一次状态"的老行为（回归比对用）。
func on_mouse_segment(seg: Dictionary) -> void:
	var game = get_parent()
	if _finished or game.is_autoplay():
		return                       # 自动播放恒为保持，不接受鼠标状态
	var t0: float = seg["t0"]
	var t1: float = seg["t1"]
	if not game.mouse_interpolation:
		_state.record(t1, judge.held_state(_is_inside(float(seg["x1"]), t1)))
		return
	var b0 := get_boundaries_at_time(clampf(t0, start_time, end_time))
	var b1 := get_boundaries_at_time(clampf(t1, start_time, end_time))
	_state.record(t0, judge.held_state(_inside_of(float(seg["x0"]), b0)))
	for span in MouseTrack.inside_spans(t0, float(seg["x0"]), t1, float(seg["x1"]),
			b0.x, b0.y, b1.x, b1.y):
		_state.record(float(span[0]), judge.held_state(true))
		_state.record(float(span[1]), judge.held_state(false))


func is_judged() -> bool:
	return _finished


## 鼠标是否落在给定边界内（与 _is_inside 同样的判据，但边界已经算好）
func _inside_of(cursor_x: float, bounds: Vector2) -> bool:
	return cursor_x >= bounds.x and cursor_x <= bounds.y


## 鼠标此刻是否停在空域的左右边界之内
func _is_inside(cursor_x: float, time: float) -> bool:
	# 超出 [start, end] 的时刻按最近的端点算：判定窗口之外用不到它，
	# 但这样"还没开始时"的状态记录与配色都不会拿到 (0,0) 这种无效边界
	var bounds := get_boundaries_at_time(clampf(time, start_time, end_time))
	return cursor_x >= bounds.x and cursor_x <= bounds.y


## 本物件贡献的判定数量（空域 / 禁区：每个判定区间 1 个，没有开头点击）
func judgement_point_count() -> int:
	if judge == null:
		return 0
	return judge.intervals.size()


## 物件还没到判定线时的配色：一律安全色（空域与禁区同此）。
## 那一段飘带不参与判定 —— 玩家还没有"保持 / 躲避"的义务，
## 而且此时区域边界还没有意义，按鼠标位置着色只会先闪危险色干扰玩家。
func _approach_color(inside: bool) -> Color:
	return color_safe


# 采样时刻 = 关键点（宽度折点）+ 流速段边界（运动折点）。
# 两类折点之间轨迹是严格直线，所以这样构建的飘带是**精确**的，不是近似采样。
# 起始/结束两条边一定在列表里（"已经过去"的那一段由着色器按顶点时刻裁掉）。
func _sample_times() -> PackedFloat64Array:
	var times := PackedFloat64Array()
	times.append(start_time)
	if speed_group != null:
		for cut in speed_group.segment_starts_between(start_time, end_time):
			times.append(cut)
	for kp in key_points:
		var t := float(kp[0])
		if t > start_time + 1e-9 and t < end_time - 1e-9:
			times.append(t)
	times.append(end_time)
	times.sort()
	var out := PackedFloat64Array()
	for t in times:
		if out.is_empty() or absf(out[out.size() - 1] - t) > 1e-9:
			out.append(t)
	return out


## 采样时刻 -> 顶点色编码（0..1 归一化到 [start, end]；R = 高 8 位、G = 低 8 位）。
## 着色器解码是 (R*255*256 + G*255)/65535；编码/解码都是线性映射，
## 于是两个顶点之间插值出来的时刻也是线性的 —— 裁剪边界和重建网格一样准。
func time_code(t: float) -> Color:
	var n := clampf((t - start_time) / _mesh_span, 0.0, 1.0)
	var code := int(round(n * 65535.0))
	return Color(float(code >> 8) / 255.0, float(code & 255) / 255.0, 0.0, 1.0)


## 建网格：一次覆盖整条飘带 [start, end]（之后每帧只平移 + 改 now_norm）
func _build_mesh() -> void:
	if not is_instance_valid(mesh_instance):
		print("RegionMesh node not found inside region scene!")
		return
	var game = get_parent()
	_mesh_ref_time = start_time
	_mesh_span = maxf(0.0001, end_time - start_time)
	var times := _sample_times()
	var surface_tool := SurfaceTool.new()
	surface_tool.begin(Mesh.PRIMITIVE_TRIANGLES)

	for i in range(times.size() - 1):
		var t0: float = times[i]
		var t1: float = times[i + 1]
		var bounds0 := get_boundaries_at_time(t0)
		var bounds1 := get_boundaries_at_time(t1)
		var z0: float = game.z_from_scroll_ms(game.scroll_ms(_mesh_ref_time, t0, speed_group))
		var z1: float = game.z_from_scroll_ms(game.scroll_ms(_mesh_ref_time, t1, speed_group))

		var v1 := Vector3(bounds0.x, 0.0, z0)
		var v2 := Vector3(bounds0.y, 0.0, z0)
		var v3 := Vector3(bounds1.x, 0.0, z1)
		var v4 := Vector3(bounds1.y, 0.0, z1)
		var c0 := time_code(t0)
		var c1 := time_code(t1)

		surface_tool.set_color(c0)
		surface_tool.add_vertex(v1)
		surface_tool.add_vertex(v2)
		surface_tool.set_color(c1)
		surface_tool.add_vertex(v3)

		surface_tool.add_vertex(v3)
		surface_tool.set_color(c0)
		surface_tool.add_vertex(v2)
		surface_tool.set_color(c1)
		surface_tool.add_vertex(v4)

	surface_tool.generate_normals()
	mesh_instance.mesh = surface_tool.commit()


## 每帧只更新：整块网格沿 z 的刚性平移 + 材质的"当前时刻"归一化值。
## z(now, t) = z(ref, t) + z(now, ref)（z 映射是线性的），所以平移是精确的。
func _update_clip(game, now: float) -> void:
	position.z = game.z_for_time(_mesh_ref_time, speed_group)
	_update_near_clip(game)
	var mat = mesh_instance.material_override if is_instance_valid(mesh_instance) else null
	if mat is ShaderMaterial:
		(mat as ShaderMaterial).set_shader_parameter("now_norm", (now - start_time) / _mesh_span)


func change_mesh_color(color):
	var mat = mesh_instance.material_override
	if mat is ShaderMaterial:
		mat.set_shader_parameter("tint", color)
	elif mat is StandardMaterial3D:
		mat.albedo_color = color


## 近端裁剪：把"画面下边界所在的 z"写进材质，画面下边界之外的片元直接丢弃。
## 飘带只有一种平面（空域平面），窗口尺寸变化时值才会变，所以只在真的变了时写。
func _update_near_clip(game) -> void:
	var near_z: float = game.near_clip_z(game.SKY_PLANE_Y)
	if absf(near_z - _clip_near_z) < 0.0005:
		return
	_clip_near_z = near_z
	var mat = mesh_instance.material_override if is_instance_valid(mesh_instance) else null
	if mat is ShaderMaterial:
		(mat as ShaderMaterial).set_shader_parameter("near_z", near_z)


# 根据歌曲时间，计算出当前光标应该在的左右边界
func get_boundaries_at_time(time: float) -> Vector2:
	# 如果时间超出了 Arc 的范围，返回一个无效值
	if time < start_time or time > end_time:
		return Vector2.ZERO # 或者其他表示无效的标记
	# 找到当前时间所在的区间
	for i in range(key_points.size() - 1):
		var p1 = key_points[i]
		var p2 = key_points[i+1]
		if time >= p1[0] and time <= p2[0]:
			# 找到了！p1 和 p2 就是我们要插值的两个点
			var t = inverse_lerp(p1[0], p2[0], time) # 计算插值因子 (0-1)

			var current_left_x = lerp(p1[1], p2[1], t)
			var current_right_x = lerp(p1[2], p2[2], t)

			return Vector2(current_left_x, current_right_x)

	return Vector2.ZERO # 理论上不会到这里
