class_name HoldNote
extends Node3D

## 地面长按：头部+ 身体。
##
## 场景里只有八个分片实体：
##  * 单轨：0.94；
##  * 左/右边界：0.97 = (轨道宽 + 单键宽)/2，向轨道外侧偏 0.015 —— 外端贴轨道边界、
##  内端贴单键边缘，并自带边界色条；
##  * 中部：1.0。
##
## 摆放方式统一：判断每条轨道该用哪种分片 -> 复制身体/头部分片 -> 乘该轨道自己的变换
## 放到轨道位置上，相邻分片自然拼成一条长按；
## 每帧再叠加"沿 z 拉伸到头尾距离"的缩放表示时长，已经判过的那一段由
## clip_behind_line 着色器按世界 z 裁掉。
##
## 判定交给专属判定器 HoldJudge。
## 多轨长按：范围内**任意一条轨道**按住即算保持，允许中途换轨 ——
## 只有"范围内没有任何轨道处于按下状态"才算一次松手。

# 头部方块在 z 方向的厚度
const HEAD_DEPTH := 0.25
const DRAW_ORDER := preload("res://Scripts/draw_order.gd")

# 轨道范围；track = lane_start
var lane_start: int = 0
var lane_end: int = 0
var track: int = 0
var head_time: float = 0.0
var tail_time: float = 0.0
var speed_group: SpeedGroup = null

var judge: HoldJudge = null

var _finished: bool = false
# 判定用的轨道状态（按住位 + 最近一次按下/抬起事件时刻）
var _lanes: HoldLaneState = null
# 自动播放：从头部起一直"按住"
var _auto_state: StateTimeline = null
# 每条轨道复制出来的分片：[身体基准变换, 头部基准变换, 身体节点, 头部节点]
var _pieces: Array = []
# 本物件所在轨道的最高几何平面
var _plane_y: float = 0.0
# 本实例自己的分片材质：近端裁剪阈值与本物件所在轨道有关，
# 不能改场景共享材质
var _clip_materials: Array[ShaderMaterial] = []
# 已经写进材质的近端裁剪阈值
var _clip_near_z: float = -INF
# 同图层、同轨道跨度内的持续时间顺序
var _duration_order := Vector2i.ZERO
# 隔帧计算的相位
var _view_phase: int = 0
@onready var _piece_body_single: MeshInstance3D = $PieceBodySingle
@onready var _piece_body_middle: MeshInstance3D = $PieceBodyMiddle
@onready var _piece_body_edge_left: MeshInstance3D = $PieceBodyEdgeLeft
@onready var _piece_body_edge_right: MeshInstance3D = $PieceBodyEdgeRight
@onready var _piece_head_single: MeshInstance3D = $PieceHeadSingle
@onready var _piece_head_middle: MeshInstance3D = $PieceHeadMiddle
@onready var _piece_head_edge_left: MeshInstance3D = $PieceHeadEdgeLeft
@onready var _piece_head_edge_right: MeshInstance3D = $PieceHeadEdgeRight


func _ready() -> void:
	var game = get_parent()
	# 分片的 z 直接就是世界 z，所以节点自己必须待在原点；
	# 否则 spawn 时写进来的 z 会整体偏掉，长按会被推到轨道远端之外、什么都看不到。
	position = Vector3.ZERO
	_view_phase = game.view_phase()
	_plane_y = game.ground_plane_y(lane_start, lane_end)
	# 长按的激活时刻用两端判定时刻
	game.schedule_activation(self, head_time, tail_time, _plane_y)
	# 分片材质来自场景，但每个实例各复制一份：着色器里的 far_z 是常量，
	# 近端裁剪阈值则按本物件所在轨道的平面高度填写 —— 见 _update_near_clip
	var far_z := game_far_z()
	# 绘制顺序与编辑器一致：多轨长按在下、单轨长按在上；同层里跨的轨道越多越先画
	var layer: int = game.LAYER_SINGLE_HOLD if lane_start == lane_end else game.LAYER_MULTI_HOLD
	var priority: int = game.layer_priority(layer, lane_end - lane_start + 1)
	_duration_order = DRAW_ORDER.hold_duration_order(
		game.chart_info, absi(lane_end - lane_start) + 1, tail_time - head_time)
	var copies: Dictionary = {}
	for piece in [_piece_body_single, _piece_body_middle, _piece_body_edge_left,
			_piece_body_edge_right, _piece_head_single, _piece_head_middle,
			_piece_head_edge_left, _piece_head_edge_right,
			_piece_body_edge_left.get_node_or_null("Strip"),
			_piece_body_edge_right.get_node_or_null("Strip"),
			_piece_head_edge_left.get_node_or_null("Strip"),
			_piece_head_edge_right.get_node_or_null("Strip")]:
		var node := piece as MeshInstance3D
		if node == null:
			continue
		var mesh: Mesh = node.mesh
		if mesh == null or not (mesh.surface_get_material(0) is ShaderMaterial):
			continue
		var source := mesh.surface_get_material(0) as ShaderMaterial
		var key := source.get_instance_id()
		if not copies.has(key):
			var mat := source.duplicate() as ShaderMaterial
			mat.set_shader_parameter("far_z", far_z)
			mat.render_priority = priority
			copies[key] = mat
			_clip_materials.append(mat)
		node.material_override = copies[key]
	_update_near_clip(game)

	_auto_state = StateTimeline.new()
	if game.is_autoplay():
		_auto_state.record(head_time, true)
	# 判定窗口内的轨道状态：单轨直接用该轨时间线，多轨由 HoldLaneState 取最优轨
	_lanes = HoldLaneState.new()
	if game.is_autoplay():
		_lanes.setup_single(_auto_state, lane_start, lane_end)
	else:
		_lanes.setup(game.track_keys, lane_start, lane_end)
	judge = HoldJudge.new()
	judge.setup(game.judgement_ticks(head_time, tail_time), head_time)


# ------------------------------------------------------------------ 判定器接口
## 还能不能接收一次键盘按下
func accepts_press() -> bool:
	return judge != null and not _finished and not judge.head_judged


## 派发时用来比较"谁离这次按下最近"的判定时刻 = 长按头部时刻
func press_target_time() -> float:
	return head_time


func is_judged() -> bool:
	return _finished


## 接收到一次键盘按下——
## 判定器给开头点击定档，其余判定点照常在 _process 里推进。
func on_press(press_time: float, _track: int) -> void:
	if judge == null or _finished:
		return
	for entry in judge.on_press(press_time):
		get_parent().add_interval_score(entry[1], _popup_position())


## 长按的飘字位置：跨轨范围中心、地面判定线高度
func _popup_position() -> Vector3:
	var game = get_parent()
	return Vector3(game.lane_center_x(lane_start, lane_end),
		game.ground_plane_y(lane_start, lane_end) - game.NOTE_PLANE_PAD, 0.0)


func game_far_z() -> float:
	return float(get_parent().NOTE_SPAWN_Z)


## 近端裁剪：把"画面下边界所在的 z"写进本实例的分片材质，画面下边界之外的片元
## 直接丢弃。
## 值只跟窗口尺寸有关，所以只在真的变了时写一次。
func _update_near_clip(game) -> void:
	var near_z: float = game.near_clip_z(_plane_y)
	if absf(near_z - _clip_near_z) < 0.0005:
		return
	_clip_near_z = near_z
	for mat in _clip_materials:
		mat.set_shader_parameter("near_z", near_z)


## 轨道摆放：按轨道范围挑分片并复制到轨道位置上
func setup_lane() -> void:
	var game = get_parent()
	if lane_start == lane_end:
		_add_piece(game, _piece_body_single, _piece_head_single,
			game.lane_transform(lane_start) * _piece_body_single.transform,
			game.lane_transform(lane_start) * _piece_head_single.transform)
		return
	for lane in range(lane_start, lane_end + 1):
		var body: MeshInstance3D = _piece_body_middle
		var head: MeshInstance3D = _piece_head_middle
		if lane == lane_start:
			body = _piece_body_edge_left
			head = _piece_head_edge_left
		elif lane == lane_end:
			body = _piece_body_edge_right
			head = _piece_head_edge_right
		var world: Vector2 = game.lane_span_world(lane_start, lane_end, lane)
		var span: Vector2 = game.lane_local_span(lane, world.x, world.y)
		var lane_xf: Transform3D = game.lane_transform(lane)
		# 身体与头部用同一段世界 x 区间
		_add_piece(game, body, head,
			lane_xf * game.lane_piece_transform(body, span.x, span.y),
			lane_xf * game.lane_piece_transform(head, span.x, span.y))


## 复制身体 / 头部分片并摆到该轨道位置
func _add_piece(game, body_piece: MeshInstance3D, head_piece: MeshInstance3D,
		body_xf: Transform3D, head_xf: Transform3D) -> void:
	# render_priority 已决定图层与轨道跨度；这里只补同跨度的持续时间顺序。
	# 偏移小于一个优先级档位，不会越过相邻图层或相邻跨度。
	var duration_shift := Vector3(
		0.0, DRAW_ORDER.hold_duration_y_offset(_duration_order), 0.0)
	body_xf.origin += duration_shift
	head_xf.origin += duration_shift
	var body := body_piece.duplicate() as MeshInstance3D
	body.name = "Body"
	body.visible = true
	var head := head_piece.duplicate() as MeshInstance3D
	head.name = "Head"
	head.visible = true
	add_child(body)
	add_child(head)
	_pieces.append([body_xf, head_xf, body, head])


func covers_lane(lane: int) -> bool:
	return lane >= lane_start and lane <= lane_end


## 本物件贡献的判定数量：开头点击 1 个 + 每个 tick 1 个
func judgement_point_count() -> int:
	if judge == null:
		return 1
	return judge.judgement_point_count()


func _process(_delta: float) -> void:
	var game = get_parent()
	if _finished:
		return
	var now: float = game.song_position_sec

	# 可见性优先：整条长按的 z 范围与可视范围不相交时，跳过每帧分片变换更新
	#
	if game.view_due(visible, _view_phase):
		# 长按实际画出来的那一段 = [clamp(now, head, tail), tail]，
		# 而且中段折点可能比两端更靠近/更远离判定线 —— 直接按这段取 z 范围
		#
		var z_range: Vector2 = game.z_range_of_samples(
			clampf(now, head_time, tail_time), tail_time, speed_group)
		visible = game.in_view(z_range.x, z_range.y, _plane_y)
	if visible:
		_update_near_clip(game)
		_update_pieces(game)

	# --- 判定 ---
	var popup := _popup_position()
	# 自动播放：输入被忽略、没人会派发按键，开头点击直接按"正好命中"补一次
	if game.is_autoplay() and not judge.head_judged and now >= head_time:
		for entry in judge.on_press(head_time):
			game.add_interval_score(entry[1], popup)
	# 提前松手宽恕：音符已经开始、范围内没有任何轨道按住、还剩 >50ms 时标记一次
	if now >= head_time and not _lanes.any_held(now) and (tail_time - now) * 1000.0 > 50.0:
		judge.mark_early_release()
	for entry in judge.step(now, _lanes):
		game.add_interval_score(entry[1], popup)

	# 长按结束：开头点击与全部 tick 都已落定 -> 收尾并回收
	if not _finished and judge.is_finished():
		_finished = true
		for entry in judge.finish(now, _lanes):
			game.add_interval_score(entry[1], popup)
		game.mark_for_destroy(self)
		return

## 每帧只叠加 z：身体沿 z 拉伸到头尾距离，头部贴在头部时刻。
##
## 持续型物件按**时间**裁：时间已经过去的部分不显示 ——
## 与编辑器演示视图一致。按时间裁而不是按世界 z 裁，反向流速下"时间还没到"
## 的一段落在判定线靠近镜头的一侧也能正常显示。
func _update_pieces(game) -> void:
	var now: float = game.song_position_sec
	var z_head: float = game.z_for_time(head_time, speed_group)
	var z_tail: float = game.z_for_time(tail_time, speed_group)
	var begin: float = clampf(now, head_time, tail_time)
	var z_begin: float = game.z_for_time(begin, speed_group)
	var z_lo: float = minf(z_begin, z_tail)
	var z_hi: float = maxf(z_begin, z_tail)
	var length: float = maxf(0.01, z_hi - z_lo)
	var mid: float = (z_lo + z_hi) * 0.5
	var body_z := Transform3D(Basis().scaled(Vector3(1.0, 1.0, length)), Vector3(0.0, 0.0, mid))
	var head_z := Transform3D(Basis(), Vector3(0.0, 0.0, z_head + HEAD_DEPTH * 0.5))
	# 头部方块也按时间裁：时间过去就不再显示
	var show_head: bool = now <= head_time
	for entry in _pieces:
		(entry[2] as MeshInstance3D).transform = (entry[0] as Transform3D) * body_z
		(entry[3] as MeshInstance3D).transform = (entry[1] as Transform3D) * head_z
		(entry[3] as MeshInstance3D).visible = show_head
