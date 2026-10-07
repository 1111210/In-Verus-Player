# arc_note.gd
class_name ArcNote
extends Node3D

## 空域（判定线之上的飘带区域）。判定用 IntervalJudge：每半拍一个判定区间，
## "保持"状态 = 鼠标停在区域左右边界之内 —— 与长按同一套机制，只是状态源不同、
## 且没有开头点击判定。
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

# 判定：与长按同一套区间机制，但"按键按下"换成"鼠标停在区域内"，且没有开头点击判定
var judge: IntervalJudge = null
var _state: StateTimeline = null
var _interval_share: float = 0.0
var _finished: bool = false

# 画面上"安全 / 危险"两种颜色（空域：在区域内 = 安全；禁区反过来）
var color_safe := Color(1.0, 0.5, 1.0, 0.3)
var color_danger := Color(1.0, 0.0, 0.0, 0.3)
# 透明材质的绘制顺序：数值越大越后画（禁区压在同位置的空域之上，避免同深度互闪）
var render_priority: int = 0

# 网格记录的是"参考时刻"下的形状：每个顶点按 scroll_ms(参考时刻 -> 该点) 摆放。
# 只要当前时刻还停在同一个流速段内，整条飘带就是刚体 —— 节点平移即可；
# 只有跨过流速段边界（轨迹出现新折点、形状真的变了）时才重建网格。
# 这就是"按需计算"：不做每帧重建，也不做每帧全量采样。
var _mesh_ref_time: float = INF
var _mesh_segment_index: int = -1


func _ready():
	# 材质只建一次：重建网格时不会丢掉当前的高亮颜色状态。
	# 着色器里丢掉世界 z > 0 的片元 = 只画"还没判到"的那一段：
	# 判定线之后的（时间已经过去的）部分不显示，也不需要每帧重建网格。
	var mat := ShaderMaterial.new()
	mat.shader = CLIP_SHADER
	mat.set_shader_parameter("tint", color_safe)
	mat.set_shader_parameter("far_z", float(get_parent().NOTE_SPAWN_Z))
	mat.render_priority = render_priority
	if is_instance_valid(mesh_instance):
		mesh_instance.material_override = mat
	var game = get_parent()
	_state = StateTimeline.new()
	if game.is_autoplay():
		_state.record(start_time, true)      # 自动播放：一直视为"保持"
	judge = IntervalJudge.new()
	judge.setup(game.judgement_intervals(start_time, end_time), start_time, false)
	_interval_share = game.base_note_score() / maxf(1.0, float(judge.intervals.size()))


func _process(_delta):
	var game = get_parent()
	var current_time: float = game.song_position_sec
	var index: int = 0
	if speed_group != null:
		index = speed_group.segment_index_at(current_time)
	# 流速段变了（或时间被拖回）才重建：形状在此之前是刚体
	if index != _mesh_segment_index or _mesh_ref_time > current_time:
		_rebuild_mesh(current_time)
		_mesh_segment_index = index

	# 参考网格不动，节点按「参考时刻 -> 当前时刻」滚过的距离整体平移
	position.z = game.z_from_scroll_ms(game.scroll_ms(current_time, _mesh_ref_time, speed_group))

	# --- 判定：状态源 = 鼠标是否停在区域左右边界之内（禁区取反） ---
	var cursor_x: float = game.sky_cursor.position.x
	var inside := _is_inside(cursor_x, current_time)
	if not game.is_autoplay():
		var held := _held_state(inside)
		if _state.state_at(current_time) != held:
			_state.record(current_time, held)
	var popup_position := Vector3(cursor_x, 0.675 + 0.35, -0.5)
	for entry in judge.step(current_time, _state):
		game.add_interval_score(entry[1], _interval_share, popup_position)
	if game.is_autoplay():
		change_mesh_color(color_safe)        # 自动播放恒为"安全"配色
	else:
		change_mesh_color(color_danger if _danger_state(inside) else color_safe)

	# 判定结束（整条飘带都过了判定线）：收尾所有延后判定并回收
	if not _finished and current_time >= end_time:
		_finished = true
		for entry in judge.finish(current_time, _state):
			game.add_interval_score(entry[1], _interval_share, popup_position)
		queue_free()
		return

	# 可见性：整条飘带的 z 范围与可视范围相交才显示；
	# 着色器已经保证"判定线之后（已判过）的那一段"不会画出来。
	var z_start: float = game.z_for_time(start_time, speed_group)
	var z_end: float = game.z_for_time(end_time, speed_group)
	visible = game.in_view(minf(z_start, z_end), maxf(z_start, z_end))


## 鼠标此刻是否停在空域的左右边界之内
func _is_inside(cursor_x: float, time: float) -> bool:
	var bounds := get_boundaries_at_time(time)
	return cursor_x >= bounds.x and cursor_x <= bounds.y


## 判定用的"保持"状态：空域 = 鼠标在区域内；禁区重写为取反
func _held_state(inside: bool) -> bool:
	return inside


## 画面上的"危险"状态：空域 = 离开区域；禁区重写为"停在区域内"
func _danger_state(inside: bool) -> bool:
	return not inside


# 采样时刻 = 关键点（宽度折点）+ 流速段边界（运动折点）。
# 两类折点之间轨迹是严格直线，所以这样构建的飘带是**精确**的，不是近似采样。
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


# 核心！按参考时刻生成网格
func _rebuild_mesh(reference_time: float) -> void:
	if not is_instance_valid(mesh_instance):
		print("RegionMesh node not found inside region scene!")
		return
	var game = get_parent()
	_mesh_ref_time = reference_time

	var times := _sample_times()
	var surface_tool := SurfaceTool.new()
	surface_tool.begin(Mesh.PRIMITIVE_TRIANGLES)

	for i in range(times.size() - 1):
		var t0: float = times[i]
		var t1: float = times[i + 1]
		var bounds0 := get_boundaries_at_time(t0)
		var bounds1 := get_boundaries_at_time(t1)
		var z0: float = game.z_from_scroll_ms(game.scroll_ms(reference_time, t0, speed_group))
		var z1: float = game.z_from_scroll_ms(game.scroll_ms(reference_time, t1, speed_group))

		var v1 := Vector3(bounds0.x, 0.0, z0)
		var v2 := Vector3(bounds0.y, 0.0, z0)
		var v3 := Vector3(bounds1.x, 0.0, z1)
		var v4 := Vector3(bounds1.y, 0.0, z1)

		surface_tool.add_vertex(v1)
		surface_tool.add_vertex(v2)
		surface_tool.add_vertex(v3)

		surface_tool.add_vertex(v3)
		surface_tool.add_vertex(v2)
		surface_tool.add_vertex(v4)

	surface_tool.generate_normals()
	mesh_instance.mesh = surface_tool.commit()


func change_mesh_color(color):
	var mat = mesh_instance.material_override
	if mat is ShaderMaterial:
		mat.set_shader_parameter("tint", color)
	elif mat is StandardMaterial3D:
		mat.albedo_color = color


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
