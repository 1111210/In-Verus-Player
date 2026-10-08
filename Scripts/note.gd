# note.gd
class_name Note
extends Node3D

## 地面单键 / 多轨按键。
##
## 渲染分片全部定义在 note.tscn 里（宽度与偏移都是场景数据，脚本只挑用哪一片）：
##   * PieceSingle      单轨按键：比轨道宽度略窄（0.94）；
##   * PieceEdgeLeft    多轨左边界：(轨道宽 + 单键宽)/2 = 0.97，向轨道外侧偏 0.015，
##                      于是外端正好落在轨道边界、内端正好落在单键边缘；
##   * PieceEdgeRight   多轨右边界：镜像；
##   * PieceMiddle      多轨中部：与轨道同宽（1.0）；
## 每个分片还各带一条边界颜色条（边界的两端），贴在整条按键最外侧。
##
## 摆放方式统一：把选中的分片按"该轨道自己的变换"放到轨道位置上（跟随轨道旋转、
## 不拉伸），相邻分片自然拼成一条完整按键。判定与单轨一致 —— 按下范围内任意一条
## 轨道都算命中。

const LANE_COUNT := 6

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

@onready var _lanes: Array = [$Lane0, $Lane1, $Lane2, $Lane3, $Lane4, $Lane5]
@onready var _piece_single: MeshInstance3D = $PieceSingle
@onready var _piece_middle: MeshInstance3D = $PieceMiddle
@onready var _piece_edge_left: MeshInstance3D = $PieceEdgeLeft
@onready var _piece_edge_right: MeshInstance3D = $PieceEdgeRight
@onready var _strip_slot_left: MeshInstance3D = $StripSlotLeft
@onready var _strip_slot_right: MeshInstance3D = $StripSlotRight


func covers_lane(lane: int) -> bool:
	return lane >= lane_start and lane <= lane_end


## 轨道摆放（由 GameMain 在 add_child 之后调用，需要读父节点的轨道表）。
## 本节点自身只承担 z（下落位置），横向/倾斜都在分片的变换里。
func setup_lane() -> void:
	var game = get_parent()
	_strip_slot_left.visible = false
	_strip_slot_right.visible = false
	for lane in LANE_COUNT:
		(_lanes[lane] as MeshInstance3D).visible = false

	if lane_start == lane_end:
		# 单轨：只摆一片"单轨按键"
		_place(_lanes[lane_start], _piece_single, game.lane_transform(lane_start))
		return

	for lane in LANE_COUNT:
		if not covers_lane(lane):
			continue
		var template: MeshInstance3D = _piece_middle
		if lane == lane_start:
			template = _piece_edge_left
		elif lane == lane_end:
			template = _piece_edge_right
		_place(_lanes[lane], template, game.lane_transform(lane))

	# 边界颜色条贴在整条按键最外侧两端
	_place_strip(_strip_slot_left, _piece_edge_left, game.lane_transform(lane_start))
	_place_strip(_strip_slot_right, _piece_edge_right, game.lane_transform(lane_end))


## 把分片模板摆到轨道位置上（模板自身的偏移一起带过去）
func _place(slot: MeshInstance3D, template: MeshInstance3D, lane_xf: Transform3D) -> void:
	slot.mesh = template.mesh
	slot.transform = lane_xf * template.transform
	slot.visible = true


func _place_strip(slot: MeshInstance3D, template: MeshInstance3D, lane_xf: Transform3D) -> void:
	var strip := template.get_node("Strip") as MeshInstance3D
	slot.mesh = strip.mesh
	slot.transform = lane_xf * template.transform * strip.transform
	slot.visible = true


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
