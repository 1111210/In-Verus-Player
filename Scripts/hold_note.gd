class_name HoldNote
extends Node3D

## 地面长按（单轨 / 多轨）：头部（短方块）+ 身体（沿轨道的长条）。
##
## 位置与空域同一套映射：z = NOTE_SPAWN_Z · D(now→t) / span，
## 所以变速、多速度组、反向流速都自动成立；已经判过的那一段由着色器裁掉。
## 判定交给 IntervalJudge（每半拍一个判定区间；开头点击 + 主体区间）。
##
## 多轨：几何同多轨按键 —— 逐轨烘焙长条，并在整条长按的**最外侧两条边**各加一条
## 高亮边界条（内部交界不画）。单轨长按没有边界条，所以"并排的两条单轨长按"与
## "一条两轨长按"在画面上可以区分开。侧轨只会出现在两端，只需要边界那种画法。
## 判定：范围内**任意一条轨道**按住即算保持，允许中途换轨 ——
## 只有"范围内没有任何轨道处于按下状态"才算一次松手。

const CLIP_SHADER: Shader = preload("res://Scripts/clip_behind_line.gdshader")
const BODY_TINT := Color(0.42, 0.62, 1.0, 0.75)
const HEAD_TINT := Color(0.55, 0.75, 1.0, 0.95)
const EDGE_TINT := Color(0.72, 0.88, 1.0, 0.95)   # 多轨长按的左右边界（比主体亮）
const EDGE_WIDTH := 0.14                          # 边界条宽度（轨道局部单位）

@onready var body_mesh: MeshInstance3D = $HoldBody
@onready var head_mesh: MeshInstance3D = $HoldHead

# 轨道范围（含两端）；track = lane_start
var lane_start: int = 0
var lane_end: int = 0
var track: int = 0
var head_time: float = 0.0
var tail_time: float = 0.0
var speed_group: SpeedGroup = null

# 局部坐标下的键宽（单轨时节点 scale.x 由 GameMain 按轨道设置）
var half_width: float = 0.5
# 头部方块在 z 方向的厚度
var head_depth: float = 0.25

var judge: IntervalJudge = null

var _mesh_ref_time: float = INF
var _mesh_segment_index: int = -1
var _interval_share: float = 0.0
var _finished: bool = false
var _body_material: ShaderMaterial = null
var _head_material: ShaderMaterial = null
var _edge_material: ShaderMaterial = null
# 多轨：各轨按键状态合成出的"范围内是否至少一条按住"
var _multi_state: StateTimeline = null
# 自动播放：从头部起一直"按住"
var _auto_state: StateTimeline = null
# 多轨时把轨道几何烘焙进网格（节点自身不带轨道变换）
var _bake_lane: bool = false


func _ready() -> void:
	_body_material = ShaderMaterial.new()
	_body_material.shader = CLIP_SHADER
	_body_material.set_shader_parameter("tint", BODY_TINT)
	_body_material.set_shader_parameter("far_z", game_far_z())
	_head_material = ShaderMaterial.new()
	_head_material.shader = CLIP_SHADER
	_head_material.set_shader_parameter("tint", HEAD_TINT)
	_head_material.set_shader_parameter("far_z", game_far_z())
	_edge_material = ShaderMaterial.new()
	_edge_material.shader = CLIP_SHADER
	_edge_material.set_shader_parameter("tint", EDGE_TINT)
	_edge_material.set_shader_parameter("far_z", game_far_z())
	if is_instance_valid(body_mesh):
		body_mesh.material_override = _body_material
	if is_instance_valid(head_mesh):
		head_mesh.material_override = _head_material

	_multi_state = StateTimeline.new()
	var game = get_parent()
	_auto_state = StateTimeline.new()
	if game.is_autoplay():
		_auto_state.record(head_time, true)
	judge = IntervalJudge.new()
	judge.setup(game.judgement_intervals(head_time, tail_time), head_time, true)
	# 计分：开头点击占 1 份，主体每个判定区间各占 1 份，合计与一个单键的满分相同
	_interval_share = game.base_note_score() / maxf(1.0, float(judge.intervals.size() + 1))


func game_far_z() -> float:
	return float(get_parent().NOTE_SPAWN_Z)


## 轨道摆放（由 GameMain 在 add_child 之后调用）
func setup_lane() -> void:
	var game = get_parent()
	if lane_start == lane_end:
		position.x = game.TRACKS_X[lane_start]
		position.y = game.TRACKS_Y[lane_start]
		scale.x = game.TRACKS_SCALE[lane_start]
		rotation_degrees.z = game.TRACKS_ROTATION[lane_start]
		return
	# 多轨：几何烘焙进网格，节点不带轨道变换；材质改为逐 surface 指定
	_bake_lane = true
	if is_instance_valid(body_mesh):
		body_mesh.material_override = null


func _process(_delta: float) -> void:
	var game = get_parent()
	var now: float = game.song_position_sec
	var index: int = 0
	if speed_group != null:
		index = speed_group.segment_index_at(now)
	if index != _mesh_segment_index or _mesh_ref_time > now:
		_rebuild_mesh(now)
		_mesh_segment_index = index
	position.z = game.z_from_scroll_ms(game.scroll_ms(now, _mesh_ref_time, speed_group))

	# --- 判定 ---
	var history := _judge_history(game, now)
	# 飘字位置：轨道范围中心上方（与单键一致）
	var popup_position := Vector3(game.lane_center_x(lane_start, lane_end), game.TRACKS_Y[lane_start] + 0.3, -0.5)
	for entry in judge.step(now, history):
		game.add_interval_score(entry[1], _interval_share, popup_position)

	# 长按结束：所有延后判定立即收尾（按当前松手时长给判定）
	if not _finished and now >= tail_time:
		_finished = true
		for entry in judge.finish(now, history):
			game.add_interval_score(entry[1], _interval_share, popup_position)
		queue_free()
		return

	# --- 可见性 ---
	var z_head: float = game.z_for_time(head_time, speed_group)
	var z_tail: float = game.z_for_time(tail_time, speed_group)
	visible = game.in_view(minf(z_head, z_tail), maxf(z_head, z_tail))


## 判定用的状态时间线：
##  * 单轨：直接用该轨的按键时间线（按键事件精确到时刻）；
##  * 多轨：把"范围内是否至少有一条轨道按下"合成成一条时间线 ——
##    中途换轨不会产生"松开"，只有全部松开才算一次松手。
func _judge_history(game, now: float) -> StateTimeline:
	# 自动播放：一直保持 -> 开头点击与每个区间都会判 Exact+
	if game.is_autoplay():
		return _auto_state
	if lane_start == lane_end:
		return game.track_history(lane_start)
	var held := false
	for lane in range(lane_start, lane_end + 1):
		if game.track_history(lane).state_at(now):
			held = true
			break
	if _multi_state.state_at(now) != held:
		_multi_state.record(now, held)
	return _multi_state


## 采样时刻 = 头 / 尾 + 之间的流速段边界（折点），这样长条是精确的
func _sample_times() -> PackedFloat64Array:
	var times := PackedFloat64Array()
	times.append(head_time)
	if speed_group != null:
		for cut in speed_group.segment_starts_between(head_time, tail_time):
			times.append(cut)
	times.append(tail_time)
	times.sort()
	var out := PackedFloat64Array()
	for t in times:
		if out.is_empty() or absf(out[out.size() - 1] - t) > 1e-9:
			out.append(t)
	return out


## 局部点 -> 网格坐标：单轨时节点带轨道变换，这里直接用局部坐标；
## 多轨时把该轨的变换烘焙进来（侧轨的倾斜与加宽随之生效）
func _point(lane: int, local_x: float, z_local: float) -> Vector3:
	if not _bake_lane:
		return Vector3(local_x, 0.0, z_local)
	return get_parent().lane_transform(lane) * Vector3(local_x, 0.0, z_local)


func _add_ribbon(surface: SurfaceTool, lane: int, x0: float, x1: float, times: PackedFloat64Array) -> void:
	var game = get_parent()
	for i in range(times.size() - 1):
		var z0: float = game.z_from_scroll_ms(game.scroll_ms(_mesh_ref_time, times[i], speed_group))
		var z1: float = game.z_from_scroll_ms(game.scroll_ms(_mesh_ref_time, times[i + 1], speed_group))
		surface.add_vertex(_point(lane, x0, z0))
		surface.add_vertex(_point(lane, x1, z0))
		surface.add_vertex(_point(lane, x0, z1))
		surface.add_vertex(_point(lane, x0, z1))
		surface.add_vertex(_point(lane, x1, z0))
		surface.add_vertex(_point(lane, x1, z1))


func _rebuild_mesh(reference_time: float) -> void:
	var game = get_parent()
	_mesh_ref_time = reference_time
	var times := _sample_times()

	# --- 身体 ---
	if is_instance_valid(body_mesh):
		if not _bake_lane:
			# 单轨：一条长条，节点带轨道变换
			var surface := SurfaceTool.new()
			surface.begin(Mesh.PRIMITIVE_TRIANGLES)
			_add_ribbon(surface, lane_start, -half_width, half_width, times)
			surface.generate_normals()
			body_mesh.mesh = surface.commit()
		else:
			# 多轨：逐轨长条 + 最外侧两条边界条（两个 surface，各自材质）
			var body := SurfaceTool.new()
			body.begin(Mesh.PRIMITIVE_TRIANGLES)
			for lane in range(lane_start, lane_end + 1):
				_add_ribbon(body, lane, -half_width, half_width, times)
			var edge := SurfaceTool.new()
			edge.begin(Mesh.PRIMITIVE_TRIANGLES)
			for lane in [lane_start, lane_end]:
				var sign_x := -1.0 if lane == lane_start else 1.0
				_add_ribbon(edge, lane, sign_x * half_width, sign_x * (half_width - EDGE_WIDTH), times)
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, body.commit_to_arrays())
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, edge.commit_to_arrays())
			mesh.surface_set_material(0, _body_material)
			mesh.surface_set_material(1, _edge_material)
			body_mesh.mesh = mesh

	# --- 头部：贴着长条起点的小方块（朝判定线方向有厚度） ---
	if is_instance_valid(head_mesh):
		var surface_head := SurfaceTool.new()
		surface_head.begin(Mesh.PRIMITIVE_TRIANGLES)
		var z0h: float = game.z_from_scroll_ms(game.scroll_ms(reference_time, head_time, speed_group))
		var z1h := z0h + head_depth
		var head_lanes: Array = [lane_start] if not _bake_lane else range(lane_start, lane_end + 1)
		for lane in head_lanes:
			surface_head.add_vertex(_point(lane, -half_width, z0h))
			surface_head.add_vertex(_point(lane, half_width, z0h))
			surface_head.add_vertex(_point(lane, -half_width, z1h))
			surface_head.add_vertex(_point(lane, -half_width, z1h))
			surface_head.add_vertex(_point(lane, half_width, z0h))
			surface_head.add_vertex(_point(lane, half_width, z1h))
		surface_head.generate_normals()
		head_mesh.mesh = surface_head.commit()

	position.z = 0.0
