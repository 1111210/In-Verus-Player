class_name HoldNote
extends Node3D

## 地面长按（单轨 / 多轨）：头部（短方块）+ 身体（沿轨道的长条）。
##
## 场景里只有八个分片实体（身体四种宽度 + 头部四种宽度，宽度与偏移都是场景数据）：
##   * 单轨：0.94（略窄于轨道）；
##   * 左/右边界：0.97 = (轨道宽 + 单键宽)/2，向轨道外侧偏 0.015 —— 外端贴轨道边界、
##     内端贴单键边缘，并自带边界色条；
##   * 中部：1.0（与轨道同宽）。
##
## 摆放方式统一：判断每条轨道该用哪种分片 -> 复制身体/头部分片 -> 乘该轨道自己的变换
## 放到轨道位置上（跟随轨道旋转、不做横向拉伸），相邻分片自然拼成一条长按；
## 每帧再叠加"沿 z 拉伸到头尾距离"的缩放表示时长，已经判过的那一段由
## clip_behind_line 着色器按世界 z 裁掉。
##
## 判定交给专属判定器 HoldJudge（每半拍一个判定区间；开头点击 + 主体区间，见 Scripts/judges/）。
## 多轨长按：范围内**任意一条轨道**按住即算保持，允许中途换轨 ——
## 只有"范围内没有任何轨道处于按下状态"才算一次松手。

# 头部方块在 z 方向的厚度（与 hold_note.tscn 里头部网格的尺寸一致）
const HEAD_DEPTH := 0.25

# 轨道范围（含两端）；track = lane_start
var lane_start: int = 0
var lane_end: int = 0
var track: int = 0
var head_time: float = 0.0
var tail_time: float = 0.0
var speed_group: SpeedGroup = null

var judge: HoldJudge = null

var _finished: bool = false
# 多轨：各轨按键状态合成出的"范围内是否至少一条按住"
var _multi_state: StateTimeline = null
# 自动播放：从头部起一直"按住"
var _auto_state: StateTimeline = null
# 每条轨道复制出来的分片：[身体基准变换, 头部基准变换, 身体节点, 头部节点]
var _pieces: Array = []
# 本物件所在轨道的最高几何平面（近端裁剪与可见性都按它算）
var _plane_y: float = 0.0
# 本实例自己的分片材质：近端裁剪阈值与本物件所在轨道有关，
# 不能改场景共享材质（否则会串到别的长按上）
var _clip_materials: Array[ShaderMaterial] = []
# 已经写进材质的近端裁剪阈值（世界 z）
var _clip_near_z: float = -INF
# 隔帧计算的相位（远处物件不必每帧都重算位置/可见性，见 GameMain.view_due）
var _view_phase: int = 0
# 预计算的活跃窗口 [起, 止]：窗口之外本物件完全不参与逐帧循环（见 VisibleWindow）
var _active_window: Vector2 = Vector2(-INF, INF)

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
	# 分片的 z 直接就是世界 z（见 _update_pieces），所以节点自己必须待在原点；
	# 否则 spawn 时写进来的 z 会整体偏掉，长按会被推到轨道远端之外、什么都看不到。
	position = Vector3.ZERO
	_view_phase = game.view_phase()
	_plane_y = game.ground_plane_y(lane_start, lane_end)
	# 长按的可见范围用两端判定时刻（与 _process 里的 in_view 判据一致）
	_active_window = game.schedule_activation(self, head_time, tail_time, _plane_y)
	# 分片材质来自场景，但每个实例各复制一份：着色器里的 far_z 是常量，
	# 近端裁剪阈值（near_z）则按本物件所在轨道的平面高度填写 —— 见 _update_near_clip
	var far_z := game_far_z()
	# 绘制顺序与编辑器一致：多轨长按在下、单轨长按在上；同层里跨的轨道越多越先画
	var layer: int = game.LAYER_SINGLE_HOLD if lane_start == lane_end else game.LAYER_MULTI_HOLD
	var priority: int = game.layer_priority(layer, lane_end - lane_start + 1)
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

	_multi_state = StateTimeline.new()
	_auto_state = StateTimeline.new()
	if game.is_autoplay():
		_auto_state.record(head_time, true)
	judge = HoldJudge.new()
	judge.setup(game.judgement_intervals(head_time, tail_time), head_time)


# ------------------------------------------------------------------ 判定器接口
## 还能不能接收一次键盘按下（开头点击只认第一次；整条长按结束后不再接收）
func accepts_press() -> bool:
	return judge != null and not _finished and not judge.head_judged


## 派发时用来比较"谁离这次按下最近"的判定时刻 = 长按头部时刻
func press_target_time() -> float:
	return head_time


func is_judged() -> bool:
	return _finished


## 接收到一次键盘按下（主程序已按"范围内最近的未判定物件"筛过）——
## 判定器给开头点击定档，其余区间照常在 _process 里推进。
func on_press(press_time: float, _track: int) -> void:
	if judge == null or _finished:
		return
	for entry in judge.on_press(press_time):
		get_parent().add_interval_score(entry[1], _popup_position())


## 长按的飘字位置：跨轨范围的中心上方
func _popup_position() -> Vector3:
	var game = get_parent()
	return Vector3(game.lane_center_x(lane_start, lane_end),
		game.TRACKS_Y[lane_start] + 0.3, -0.5)


func game_far_z() -> float:
	return float(get_parent().NOTE_SPAWN_Z)


## 近端裁剪：把"画面下边界所在的 z"写进本实例的分片材质，画面下边界之外的片元
## 直接丢弃（长按身体会沿 z 拉得很长，靠近镜头的那一截没有画的必要）。
## 值只跟窗口尺寸有关，所以只在真的变了时写一次。
func _update_near_clip(game) -> void:
	var near_z: float = game.near_clip_z(_plane_y)
	if absf(near_z - _clip_near_z) < 0.0005:
		return
	_clip_near_z = near_z
	for mat in _clip_materials:
		mat.set_shader_parameter("near_z", near_z)


## 轨道摆放（由 GameMain 在 add_child 之后调用）：按轨道范围挑分片并复制到轨道位置上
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
		# 身体与头部用同一段世界 x 区间（头部宽 0.97/1.0，靠 lane_piece_transform 按各自宽度换算）
		_add_piece(game, body, head,
			lane_xf * game.lane_piece_transform(body, span.x, span.y),
			lane_xf * game.lane_piece_transform(head, span.x, span.y))


## 复制身体 / 头部分片并摆到该轨道位置（分片自带偏移与边界色条一并带过去）
func _add_piece(game, body_piece: MeshInstance3D, head_piece: MeshInstance3D,
		body_xf: Transform3D, head_xf: Transform3D) -> void:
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


## 本物件贡献的判定数量：开头点击 1 个 + 每个判定区间 1 个
func judgement_point_count() -> int:
	if judge == null:
		return 1
	return judge.intervals.size() + 1


func _process(_delta: float) -> void:
	var game = get_parent()
	var now: float = game.song_position_sec
	# 活跃窗口走完就彻底停掉（延后判定由窗口里的 finish 收尾）
	if now > _active_window.y:
		set_process(false)
		return

	# 可见性优先：整条长按的 z 范围与可视范围不相交时，跳过每帧分片变换更新
	# （可见时每帧算；远在轨道之外时隔帧算 —— 判定逻辑不受影响，仍然每帧跑）
	if game.view_due(visible, _view_phase):
		# 长按实际画出来的那一段 = [clamp(now, head, tail), tail]（见 _update_pieces），
		# 而且中段折点可能比两端更靠近/更远离判定线 —— 直接按这段取 z 范围
		# （用未钳制的首尾会把"两端都出了画面、只有中段可见"的长按整条判成不可见）
		var z_range: Vector2 = game.z_range_of_samples(
			clampf(now, head_time, tail_time), tail_time, speed_group)
		visible = game.in_view(z_range.x, z_range.y, _plane_y)
	if visible:
		_update_near_clip(game)
		_update_pieces(game)

	# --- 判定 ---
	var history := _judge_history(game, now)
	var popup := _popup_position()
	# 自动播放：输入被忽略、没人会派发按键，开头点击直接按"正好命中"补一次
	if game.is_autoplay() and not judge.head_judged and now >= head_time:
		for entry in judge.on_press(head_time):
			game.add_interval_score(entry[1], popup)
	for entry in judge.step(now, history):
		game.add_interval_score(entry[1], popup)

	# 长按结束：所有延后判定立即收尾（按当前松手时长给判定）
	if not _finished and now >= tail_time:
		_finished = true
		for entry in judge.finish(now, history):
			game.add_interval_score(entry[1], popup)
		queue_free()
		return

## 每帧只叠加 z：身体沿 z 拉伸到头尾距离，头部贴在头部时刻（横向不拉伸）。
##
## 持续型物件按**时间**裁：时间已经过去的部分（当前时刻之前）不显示 ——
## 与编辑器演示视图一致。按时间裁而不是按世界 z 裁，反向流速下"时间还没到"
## 的一段落在判定线靠近镜头的一侧（z > 0）也能正常显示。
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


## 判定用的状态时间线：
##  * 自动播放：一直保持；
##  * 单轨：直接用该轨的按键时间线（按键事件精确到时刻）；
##  * 多轨：把"范围内是否至少有一条轨道按下"合成成一条时间线 ——
##    中途换轨不会产生"松开"，只有全部松开才算一次松手。
func _judge_history(game, now: float) -> StateTimeline:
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
