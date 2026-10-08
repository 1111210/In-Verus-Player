class_name HoldNote
extends Node3D

## 地面长按（单轨 / 多轨）：头部（短方块）+ 身体（沿轨道的长条）。
##
## 渲染与单轨单键同一套做法：**场景里预置了 6 条轨道 ×（身体 / 头部）+ 左右边界**
## 的真实 MeshInstance3D 分片，脚本只按轨道范围摆放、并按头尾时刻拉伸身体：
##   * 身体分片用一个"深度 1"的长方体，沿 z 缩放 = 头到尾的距离；
##   * 头部立方体摆在头部时刻的位置；
##   * 多轨时最左/最右轨道的外侧各显示一条亮边界，内部交界不画
##     （所以"并排的两条单轨长按"与"一条多轨长按"能区分开）。
## 已经判过的那一段由 clip_behind_line 着色器按世界 z 裁掉。
##
## 判定交给 IntervalJudge（每半拍一个判定区间；开头点击 + 主体区间）。
## 多轨长按：范围内**任意一条轨道**按住即算保持，允许中途换轨 ——
## 只有"范围内没有任何轨道处于按下状态"才算一次松手。

const LANE_COUNT := 6
# 边界分片中心在轨道局部坐标里的位置（外缘与轨道外缘对齐）
const EDGE_OFFSET := 0.5 - 0.07
# 头部方块在 z 方向的厚度（与 hold_note.tscn 里 BoxMesh_head 的尺寸一致）
const HEAD_DEPTH := 0.25

@onready var _bodies: Array = [$Body0, $Body1, $Body2, $Body3, $Body4, $Body5]
@onready var _heads: Array = [$Head0, $Head1, $Head2, $Head3, $Head4, $Head5]
@onready var _edges: Array = [$EdgeLeft, $EdgeRight]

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


func _ready() -> void:
	# 分片材质来自场景；着色器里的 far_z 与 NOTE_SPAWN_Z 保持一致（常量，设一次即可）
	var far_z := game_far_z()
	for piece in _bodies + _heads + _edges:
		var mat := (piece as MeshInstance3D).mesh.surface_get_material(0)
		if mat is ShaderMaterial:
			(mat as ShaderMaterial).set_shader_parameter("far_z", far_z)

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
	var multi := lane_end > lane_start
	for lane in LANE_COUNT:
		var on := lane >= lane_start and lane <= lane_end
		(_bodies[lane] as MeshInstance3D).visible = on
		(_heads[lane] as MeshInstance3D).visible = on
	for edge in _edges:
		(edge as MeshInstance3D).visible = multi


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


## 按当前歌曲时间摆放各分片：身体沿 z 拉伸，头部贴在头部时刻
func _update_pieces(game) -> void:
	var z_head: float = game.z_for_time(head_time, speed_group)
	var z_tail: float = game.z_for_time(tail_time, speed_group)
	var z_lo: float = minf(z_head, z_tail)
	var z_hi: float = maxf(z_head, z_tail)
	var length: float = maxf(0.01, z_hi - z_lo)
	var mid: float = (z_lo + z_hi) * 0.5
	var multi := lane_end > lane_start
	for lane in LANE_COUNT:
		if not covers_lane(lane):
			continue
		var lane_xf: Transform3D = game.lane_transform(lane)
		(_bodies[lane] as MeshInstance3D).transform = lane_xf * Transform3D(
			Basis().scaled(Vector3(1.0, 1.0, length)), Vector3(0.0, 0.0, mid))
		(_heads[lane] as MeshInstance3D).transform = lane_xf * Transform3D(
			Basis(), Vector3(0.0, 0.0, z_head + HEAD_DEPTH * 0.5))
	if multi:
		for i in 2:
			var lane: int = lane_start if i == 0 else lane_end
			var sign_x: float = -1.0 if i == 0 else 1.0
			(_edges[i] as MeshInstance3D).transform = game.lane_transform(lane) * Transform3D(
				Basis().scaled(Vector3(1.0, 1.0, length)), Vector3(sign_x * EDGE_OFFSET, 0.0, mid))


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
