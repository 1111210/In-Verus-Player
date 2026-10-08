# note.gd
class_name Note
extends Node3D

## 地面单键 / 多轨按键。
##
## 渲染与单轨完全一致：**场景里预置了 6 个轨道分片 + 左右两个边界分片**，
## 每个分片都是真实的 MeshInstance3D（网格与材质都在 note.tscn 里），
## 脚本只按轨道范围摆放它们（节点变换），不再在程序里生成几何体。
##   * 单轨：只显示那一条轨道的分片（= 原来的单键外观）；
##   * 多轨：显示范围内的所有轨道分片，并在最左/最右轨道的外侧各显示一条亮边界；
##     内部交界处没有边界，所以"一条多轨按键"与"并排的单轨按键"能区分开。
##
## 判定：与单轨完全一致，只是**按下范围内任意一条轨道**都算命中。

const LANE_COUNT := 6
# 边界分片中心在轨道局部坐标里的位置（让它的外缘与轨道外缘对齐）
const EDGE_OFFSET := 0.5 - 0.08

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

@onready var _lane_pieces: Array = [$Lane0, $Lane1, $Lane2, $Lane3, $Lane4, $Lane5]
@onready var _edge_left: MeshInstance3D = $EdgeLeft
@onready var _edge_right: MeshInstance3D = $EdgeRight


func covers_lane(lane: int) -> bool:
	return lane >= lane_start and lane <= lane_end


## 轨道摆放（由 GameMain 在 add_child 之后调用，需要读父节点的轨道表）。
## 本节点自身只承担 z（下落位置），横向/倾斜/加宽都交给各分片的变换。
func setup_lane() -> void:
	var game = get_parent()
	for lane in LANE_COUNT:
		var piece: MeshInstance3D = _lane_pieces[lane]
		var on := covers_lane(lane)
		piece.visible = on
		if on:
			piece.transform = game.lane_transform(lane)
	var multi := lane_end > lane_start
	_edge_left.visible = multi
	_edge_right.visible = multi
	if multi:
		_edge_left.transform = game.lane_transform(lane_start) * Transform3D(
			Basis(), Vector3(-EDGE_OFFSET, 0.0, 0.0))
		_edge_right.transform = game.lane_transform(lane_end) * Transform3D(
			Basis(), Vector3(EDGE_OFFSET, 0.0, 0.0))


func _process(_delta):
	var game = get_parent()
	var current_time: float = game.song_position_sec

	# 位置：判定时刻落在判定线上，其它时刻按 D(t) = ∫_t^{t_judge} v du 反推。
	# 与编辑器演示视图同一套算法 —— 变速时**已经在场上的物件**也会立刻重排。
	position.z = game.z_for_time(target_time, speed_group)

	# 自动播放：到达判定线即判 Exact+（输入被忽略）
	if game.is_autoplay():
		if current_time >= target_time:
			game.add_score("Exact+", _popup_position(game))
			judged = true
			queue_free()
			return
		visible = game.in_view(position.z, position.z)
		return

	# 判定窗口结束后按**时间**回收
	if current_time > target_time + game.JUDGE_WINDOW_BREAK:
		print("Break!")
		game.add_score("Break", _popup_position(game))
		judged = true
		queue_free()
		return

	# 可见性：落在可视范围内才显示 —— 判定平面后方的物件照样显示
	visible = game.in_view(position.z, position.z)


## 飘字位置：键宽中心上方（多轨取范围中心）
func _popup_position(game) -> Vector3:
	return Vector3(game.lane_center_x(lane_start, lane_end),
		game.TRACKS_Y[lane_start] + 0.3, -0.5)


func get_is_note() -> bool:
	return true
