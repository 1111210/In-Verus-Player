# note.gd
class_name Note
extends Node3D

## 地面单键 / 多轨按键。
##
## 场景里只有四个分片实体（宽度与偏移都是场景数据）：
##   * PieceSingle      单轨按键：比轨道宽度略窄（0.94）；
##   * PieceEdgeLeft    多轨左边界：(轨道宽 + 单键宽)/2 = 0.97，向轨道外侧偏 0.015，
##                      于是外端正好落在轨道边界、内端正好落在单键边缘，并自带边界色条；
##   * PieceEdgeRight   多轨右边界：镜像；
##   * PieceMiddle      多轨中部：与轨道同宽（1.0）。
##
## 摆放方式统一：判断每条轨道该用哪种分片 -> 复制那个分片 -> 乘上该轨道自己的变换
## 放到轨道位置上（跟随轨道旋转、不拉伸）。因为每种分片的宽度就是照轨道边界算好的，
## 相邻分片自然拼成一条完整按键，边界色条也随分片一起贴在最外侧。
##
## 判定与单轨一致 —— 按下范围内任意一条轨道都算命中。

# 这个Note应该被击中的时间（秒）
var target_time: float = 0.0
# 轨道范围（含两端）；track = lane_start，供旧代码/飘字位置使用
var lane_start: int = 1
var lane_end: int = 1
var track: int = 1
# 所属速度组（由 GameMain 按谱面指定；null = 默认组）
var speed_group: SpeedGroup = null
# 是否已经被判定（判定后应立刻视为消失：queue_free 要到帧末才生效，
# 同帧的另一个按键必须能去找下一个物件）
var judged: bool = false
# 单键判定器：只负责"这次按下落在哪一档"（派发由 GameMain._dispatch_presses 负责）
var judge: TapJudge = null
# 隔帧计算的相位（远处物件不必每帧都重算位置/可见性，见 GameMain.view_due）
var _view_phase: int = 0
# 预计算的活跃窗口 [起, 止]：窗口之外本物件完全不参与逐帧循环（见 VisibleWindow）
var _active_window: Vector2 = Vector2(-INF, INF)
# 本物件在绘制顺序里的名次（见 GameMain.layer_priority：数值越大越靠上层）
var _draw_order: int = 0
# 每提升一名，分片沿 y 抬高一点点（只用于不透明单键的重叠决胜，肉眼不可见）
const DRAW_ORDER_EPS := 0.0001

@onready var _piece_single: MeshInstance3D = $PieceSingle
@onready var _piece_middle: MeshInstance3D = $PieceMiddle
@onready var _piece_edge_left: MeshInstance3D = $PieceEdgeLeft
@onready var _piece_edge_right: MeshInstance3D = $PieceEdgeRight


func _ready() -> void:
	var game = get_parent()
	_view_phase = game.view_phase()
	var layer: int = game.LAYER_SINGLE_TAP if lane_start == lane_end else game.LAYER_MULTI_TAP
	_draw_order = game.layer_priority(layer, lane_end - lane_start + 1)
	judge = TapJudge.new()
	judge.setup(target_time)
	_active_window = game.schedule_activation(self, target_time, target_time,
		game.ground_plane_y(lane_start, lane_end))


# ------------------------------------------------------------------ 判定器接口
## 主程序派发"一次键盘按下"时用来筛选：还没判定过的物件才能收
func accepts_press() -> bool:
	return not judged


## 派发时用来比较"谁离这次按下最近"的判定时刻
func press_target_time() -> float:
	return target_time


func is_judged() -> bool:
	return judged


## 接收到一次键盘按下（主程序已按"范围内最近的未判定物件"筛过）——
## 判定器给档位，然后立刻从画面 / 判定里消失。
func on_press(press_time: float, track: int) -> void:
	if judged:
		return
	judged = true
	var game = get_parent()
	game.add_score(judge.verdict_for(press_time),
		Vector3(game.TRACKS_X[track], game.TRACKS_Y[track] + 0.3, -0.5))
	visible = false
	queue_free()


func covers_lane(lane: int) -> bool:
	return lane >= lane_start and lane <= lane_end


## 本物件贡献的判定数量（单键 / 多轨按键：1 个）
func judgement_point_count() -> int:
	return 1


## 轨道摆放（由 GameMain 在 add_child 之后调用，需要读父节点的轨道表）。
## 本节点自身只承担 z（下落位置），横向/倾斜都在复制出来的分片变换里。
func setup_lane() -> void:
	var game = get_parent()
	if lane_start == lane_end:
		# 单轨：保持模板原宽度（比轨道略窄），不做拉伸
		_add_piece(_piece_single, game.lane_transform(lane_start) * _piece_single.transform)
		return
	for lane in range(lane_start, lane_end + 1):
		var template: MeshInstance3D = _piece_middle
		if lane == lane_start:
			template = _piece_edge_left
		elif lane == lane_end:
			template = _piece_edge_right
		var world: Vector2 = game.lane_span_world(lane_start, lane_end, lane)
		var span: Vector2 = game.lane_local_span(lane, world.x, world.y)
		_add_piece(template, game.lane_transform(lane)
			* game.lane_piece_transform(template, span.x, span.y))


## 复制一个分片实体并摆到指定轨道位置（分片自带的偏移与边界色条一并带过去）
func _add_piece(template: MeshInstance3D, xf: Transform3D) -> void:
	var piece := template.duplicate() as MeshInstance3D
	piece.name = "Piece"
	piece.visible = true
	# 单键是不透明的：render_priority 对不透明物体无效，重叠（非法谱面）时只能靠
	# 深度决胜。这里按图层顺序加一点点 y 偏移（0.0001 量级，肉眼不可见），
	# 让"单轨压在多轨之上、同层里跨得越多越靠下"与编辑器一致。
	xf.origin.y += float(_draw_order) * DRAW_ORDER_EPS
	piece.transform = xf
	add_child(piece)


func _process(_delta):
	var game = get_parent()
	var current_time: float = game.song_position_sec
	# 活跃窗口走完就彻底停掉（之后不会再有可见区间，也不会再需要判定）
	if current_time > _active_window.y:
		set_process(false)
		return

	# 位置：判定时刻落在判定线上，其它时刻按 D(t) = ∫_t^{t_judge} v du 反推。
	# 与编辑器演示视图同一套算法 —— 变速时**已经在场上的物件**也会立刻重排。
	# 可见时每帧算；远在轨道之外时隔帧算（判定仍然每帧跑，不会漏判）。
	if game.view_due(visible, _view_phase):
		# 本物件所在轨道范围里最高的几何面：近端裁剪（画面下边界之外不画）按它算
		var plane_y: float = game.ground_plane_y(lane_start, lane_end)
		position.z = game.z_for_time(target_time, speed_group)
		visible = game.in_view(position.z, position.z, plane_y)

	# 自动播放：到达判定线即判 Exact+（输入被忽略）
	if game.is_autoplay():
		if current_time >= target_time:
			game.add_score("Exact+", _popup_position(game))
			judged = true
			queue_free()
			return
		return

	# 判定窗口结束后按**时间**回收
	if current_time > target_time + TapJudge.WINDOW:
		print("Break!")
		game.add_score("Break", _popup_position(game))
		judged = true
		queue_free()
		return


## 飘字位置：键宽中心上方（多轨取范围中心）
func _popup_position(game) -> Vector3:
	return Vector3(game.lane_center_x(lane_start, lane_end),
		game.TRACKS_Y[lane_start] + 0.3, -0.5)
