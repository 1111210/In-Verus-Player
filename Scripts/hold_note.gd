class_name HoldNote
extends Node3D

## 地面长按（单轨 / 多轨）：头部（短方块）+ 身体（沿轨道的长条）。
##
## 渲染分片与单键同一套思路，全部定义在 hold_note.tscn 里：
##   * PieceBody*/PieceHead* 各有 单轨 / 左边界 / 中部 / 右边界 四种宽度
##     （单轨 0.94 略窄于轨道，边界 0.97 = (轨道宽+单键宽)/2 并向轨道外侧偏 0.015，
##      中部 1.0 与轨道同宽），并各带一条边界颜色条；
##   * 摆放统一：把选中的分片按"该轨道自己的变换"放到轨道位置上（跟随轨道旋转、
##     不做横向拉伸），多轨时相邻分片自然拼成一条长按；身体沿 z 拉伸表示头尾时长，
##     已经判过的那一段由 clip_behind_line 着色器按世界 z 裁掉。
##
## 判定交给 IntervalJudge（每半拍一个判定区间；开头点击 + 主体区间）。
## 多轨长按：范围内**任意一条轨道**按住即算保持，允许中途换轨 ——
## 只有"范围内没有任何轨道处于按下状态"才算一次松手。

const LANE_COUNT := 6
# 头部方块在 z 方向的厚度（与 hold_note.tscn 里 PieceHead* 的尺寸一致）
const HEAD_DEPTH := 0.25

@onready var _bodies: Array = [$Body0, $Body1, $Body2, $Body3, $Body4, $Body5]
@onready var _heads: Array = [$Head0, $Head1, $Head2, $Head3, $Head4, $Head5]
@onready var _strip_slots: Array = [$StripSlotLeft, $StripSlotRight]
@onready var _piece_body_single: MeshInstance3D = $PieceBodySingle
@onready var _piece_body_middle: MeshInstance3D = $PieceBodyMiddle
@onready var _piece_body_edge_left: MeshInstance3D = $PieceBodyEdgeLeft
@onready var _piece_body_edge_right: MeshInstance3D = $PieceBodyEdgeRight
@onready var _piece_head_single: MeshInstance3D = $PieceHeadSingle
@onready var _piece_head_middle: MeshInstance3D = $PieceHeadMiddle
@onready var _piece_head_edge_left: MeshInstance3D = $PieceHeadEdgeLeft
@onready var _piece_head_edge_right: MeshInstance3D = $PieceHeadEdgeRight

# 轨道范围（含两端）；track = lane_start
var lane_start: int = 0
var lane_end: int = 0
var track: int = 0
var head_time: float = 0.0
var tail_time: float = 0.0
var speed_group: SpeedGroup = null

var judge: IntervalJudge = null

var _interval_share: float = 0.0
var _finished: bool = false
# 多轨：各轨按键状态合成出的"范围内是否至少一条按住"
var _multi_state: StateTimeline = null
# 自动播放：从头部起一直"按住"
var _auto_state: StateTimeline = null
# setup_lane 里算好的分片基准变换（轨道变换 × 分片自身偏移），每帧只叠加 z
var _body_base: Array = []
var _head_base: Array = []
var _strip_base: Array = []


func _ready() -> void:
	# 分片材质来自场景；着色器里的 far_z 与 NOTE_SPAWN_Z 保持一致（常量，设一次即可）
	var far_z := game_far_z()
	for piece in _bodies + _heads + _strip_slots:
		var mesh: Mesh = (piece as MeshInstance3D).mesh
		if mesh != null and mesh.surface_get_material(0) is ShaderMaterial:
			(mesh.surface_get_material(0) as ShaderMaterial).set_shader_parameter("far_z", far_z)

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


## 轨道摆放（由 GameMain 在 add_child 之后调用）：按轨道范围挑分片、放到轨道位置
func setup_lane() -> void:
	var game = get_parent()
	_body_base = []
	_head_base = []
	_strip_base = []
	for i in LANE_COUNT:
		_body_base.append(null)
		_head_base.append(null)
	for slot in _bodies + _heads + _strip_slots:
		(slot as MeshInstance3D).visible = false

	if lane_start == lane_end:
		_setup_piece(lane_start, game, _piece_body_single, _piece_head_single, false)
		return
	for lane in range(lane_start, lane_end + 1):
		if lane == lane_start:
			_setup_piece(lane, game, _piece_body_edge_left, _piece_head_edge_left, true)
		elif lane == lane_end:
			_setup_piece(lane, game, _piece_body_edge_right, _piece_head_edge_right, true)
		else:
			_setup_piece(lane, game, _piece_body_middle, _piece_head_middle, false)


func _setup_piece(lane: int, game, body_piece: MeshInstance3D, head_piece: MeshInstance3D, with_strip: bool) -> void:
	var lane_xf: Transform3D = game.lane_transform(lane)
	var body: MeshInstance3D = _bodies[lane]
	body.mesh = body_piece.mesh
	body.visible = true
	_body_base[lane] = lane_xf * body_piece.transform
	var head: MeshInstance3D = _heads[lane]
	head.mesh = head_piece.mesh
	head.visible = true
	_head_base[lane] = lane_xf * head_piece.transform
	if with_strip:
		var index: int = 0 if lane == lane_start else 1
		var slot: MeshInstance3D = _strip_slots[index]
		var strip := body_piece.get_node("Strip") as MeshInstance3D
		slot.mesh = strip.mesh
		slot.visible = true
		_strip_base.append([index, _body_base[lane] * strip.transform])


func covers_lane(lane: int) -> bool:
	return lane >= lane_start and lane <= lane_end


func _process(_delta: float) -> void:
	var game = get_parent()
	var now: float = game.song_position_sec

	_update_pieces(game)

	# --- 判定 ---
	var history := _judge_history(game, now)
	var popup_position := Vector3(game.lane_center_x(lane_start, lane_end),
		game.TRACKS_Y[lane_start] + 0.3, -0.5)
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


## 每帧只叠加 z：身体沿 z 拉伸到头尾距离，头部贴在头部时刻
func _update_pieces(game) -> void:
	var z_head: float = game.z_for_time(head_time, speed_group)
	var z_tail: float = game.z_for_time(tail_time, speed_group)
	var z_lo: float = minf(z_head, z_tail)
	var z_hi: float = maxf(z_head, z_tail)
	var length: float = maxf(0.01, z_hi - z_lo)
	var mid: float = (z_lo + z_hi) * 0.5
	var body_z := Transform3D(Basis().scaled(Vector3(1.0, 1.0, length)), Vector3(0.0, 0.0, mid))
	var head_z := Transform3D(Basis(), Vector3(0.0, 0.0, z_head + HEAD_DEPTH * 0.5))
	for lane in LANE_COUNT:
		if _body_base[lane] != null:
			(_bodies[lane] as MeshInstance3D).transform = (_body_base[lane] as Transform3D) * body_z
		if _head_base[lane] != null:
			(_heads[lane] as MeshInstance3D).transform = (_head_base[lane] as Transform3D) * head_z
	for entry in _strip_base:
		(_strip_slots[entry[0]] as MeshInstance3D).transform = (entry[1] as Transform3D) * body_z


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
