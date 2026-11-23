# note.gd
class_name Note
extends Node3D

## 地面单键 / 多轨按键。
##
## 场景里只有四个分片实体：
##  * PieceSingle 单轨按键：比轨道宽度略窄；
##  * PieceEdgeLeft 多轨左边界：自带边界色条；
##  * PieceEdgeRight 多轨右边界：镜像；
##  * PieceMiddle 多轨中部：与轨道同宽。
##
## 摆放方式：按显示轨道逐条铺设分片。跨轨按键覆盖的缝隙也按一条轨道处理：
## 临时轨道存在时它是完整轨道；临时轨道不存在时仍会铺一个与缝隙同宽的分片，
## 使按键保持连续。分片宽度直接取自当前轨道几何，因此中间四条轨道淡入收拢时
## 按键会一起收窄。
##
## 判定与单轨一致 —— 按下范围内任意一条轨道都算命中。

# 这个Note应该被击中的时间
var target_time: float = 0.0
# 轨道范围（谱面轨道编号：0..5 与临时轨道 1.5 / 2.5 / 3.5）
var lane_start: float = 1.0
var lane_end: float = 1.0
# 所属速度组
var speed_group: SpeedGroup = null
# 是否已经被判定
var judged: bool = false
# 单键判定器：只负责"这次按下落在哪一档"
var judge: TapJudge = null
# 隔帧计算的相位
var _view_phase: int = 0
# 本物件在绘制顺序里的名次
var _draw_order: int = 0
# 每提升一名，分片沿 y 抬高一点点
const DRAW_ORDER_EPS := 0.0001

# 轨道范围对应的显示下标（0..8）与轨道数量
var _lane_first: int = 1
var _lane_last: int = 1
var _span_count: int = 1
# 本帧实际绘制的轨道（跨轨按键会补上临时轨道不存在的缝隙分片）
var _available_lanes: Array = []
var _available_mask: int = 0
var _single_style: bool = false
# 每个分片：{ lane, node, template }
var _pieces: Array = []
# 上次构建分片时使用的轨道布局版本
var _layout_revision: int = -1

@onready var _piece_single: MeshInstance3D = $PieceSingle
@onready var _piece_middle: MeshInstance3D = $PieceMiddle
@onready var _piece_edge_left: MeshInstance3D = $PieceEdgeLeft
@onready var _piece_edge_right: MeshInstance3D = $PieceEdgeRight


func _ready() -> void:
	var game = get_parent()
	_view_phase = game.view_phase()
	_lane_first = mini(TrackGeometry.display_index_of(lane_start),
		TrackGeometry.display_index_of(lane_end))
	_lane_last = maxi(TrackGeometry.display_index_of(lane_start),
		TrackGeometry.display_index_of(lane_end))
	_span_count = _lane_last - _lane_first + 1
	var layer: int = DrawOrder.LAYER_SINGLE_TAP if _span_count == 1 \
		else DrawOrder.LAYER_MULTI_TAP
	_draw_order = DrawOrder.layer_priority(layer, _span_count)
	judge = TapJudge.new()
	judge.setup(target_time)
	game.schedule_activation(self, target_time, target_time,
		TrackGeometry.ground_plane_y(_lane_first, _lane_last))


# ------------------------------------------------------------------ 判定器接口
## 主程序派发"一次键盘按下"时用来筛选：还没判定过的物件才能收
func accepts_press() -> bool:
	return not judged


## 派发时用来比较"谁离这次按下最近"的判定时刻
func press_target_time() -> float:
	return target_time


func is_judged() -> bool:
	return judged


## 接收到一次键盘按下——
## 判定器给档位，然后立刻从画面 / 判定里消失。
func on_press(press_time: float, _track: int) -> void:
	if judged:
		return
	judged = true
	var game = get_parent()
	game.apply_judgement(judge.verdict_for(press_time), _popup_position())
	game.mark_for_destroy(self)


## track 是显示轨道下标（0..8）。跨轨按键覆盖范围内任意一条轨道都算命中。
func covers_lane(track: int) -> bool:
	return track >= _lane_first and track <= _lane_last


## 本物件贡献的判定数量
func judgement_point_count() -> int:
	return 1


## 轨道摆放：按当前轨道几何为覆盖范围内的每条可用轨道铺一个分片。
func setup_lane() -> void:
	_layout_revision = get_parent().lane_layout_revision
	_refresh_lane_layout(true)


func _refresh_lane_layout(force: bool) -> void:
	var game = get_parent()
	var presence: float = game.lane_presence
	var mask := TrackGeometry.note_render_mask(_lane_first, _lane_last, presence)
	if force or mask != _available_mask:
		_available_mask = mask
		_available_lanes = TrackGeometry.indexes_from_mask(mask)
		_single_style = _available_lanes.size() == 1
		_rebuild_pieces()
	else:
		_update_piece_geometry()


func _rebuild_pieces() -> void:
	for entry in _pieces:
		var old: MeshInstance3D = entry["node"]
		if is_instance_valid(old):
			old.visible = false
			old.queue_free()
	_pieces.clear()
	if _available_lanes.is_empty():
		return
	if _single_style:
		var lane := int(_available_lanes[0])
		_pieces.append({
			"lane": lane,
			"node": _duplicate_piece(_piece_single),
			"template": _piece_single,
		})
	else:
		for slot in _available_lanes.size():
			var template: MeshInstance3D = _piece_middle
			if slot == 0:
				template = _piece_edge_left
			elif slot == _available_lanes.size() - 1:
				template = _piece_edge_right
			_pieces.append({
				"lane": int(_available_lanes[slot]),
				"node": _duplicate_piece(template),
				"template": template,
			})
	_update_piece_geometry()


func _duplicate_piece(template: MeshInstance3D) -> MeshInstance3D:
	var piece := template.duplicate() as MeshInstance3D
	piece.name = "Piece"
	piece.visible = true
	add_child(piece)
	return piece


func _update_piece_geometry() -> void:
	var game = get_parent()
	var presence: float = game.lane_presence
	for slot in _pieces.size():
		var entry: Dictionary = _pieces[slot]
		var lane := int(entry["lane"])
		var template: MeshInstance3D = entry["template"]
		var node: MeshInstance3D = entry["node"]
		var xf: Transform3D
		if _single_style:
			xf = TrackGeometry.lane_transform(lane, presence) * template.transform
		else:
			var world := TrackGeometry.piece_world_span(_available_lanes, slot, presence)
			var span := TrackGeometry.lane_local_span(lane, presence, world.x, world.y)
			xf = TrackGeometry.lane_transform(lane, presence) \
				* TrackGeometry.lane_piece_transform(template, span.x, span.y)
		# 单键是不透明的：render_priority 对不透明物体无效，重叠时只能靠
		# 深度决胜。这里按图层顺序加一点点 y 偏移，
		# 让"单轨压在多轨之上、同层里跨得越多越靠下"与编辑器一致。
		xf.origin.y += float(_draw_order) * DRAW_ORDER_EPS
		node.transform = xf


func _process(_delta):
	var game = get_parent()
	if judged:
		return
	if game.lane_layout_revision != _layout_revision:
		_layout_revision = game.lane_layout_revision
		_refresh_lane_layout(false)
	var current_time: float = game.song_position_sec

	# 位置：判定时刻落在判定线上，其它时刻按 D(t) = ∫_t^{t_judge} v du 反推。
	# 与编辑器演示视图同一套算法 —— 变速时**已经在场上的物件**也会立刻重排。
	# 可见时每帧算；远在轨道之外时隔帧算。
	if game.view_due(visible, _view_phase):
		# 本物件所在轨道范围里最高的几何面：近端裁剪按它算
		var plane_y := TrackGeometry.ground_plane_y(_lane_first, _lane_last)
		position.z = game.z_for_time(target_time, speed_group)
		visible = not _available_lanes.is_empty() \
			and game.in_view(position.z, position.z, plane_y)

	# 自动播放：到达判定线即判 Exact+
	if game.is_autoplay():
		if current_time >= target_time:
			game.apply_judgement("Exact+", _popup_position())
			judged = true
			game.mark_for_destroy(self)
			return
		return

	# 超过 +100ms 仍没人按 -> Break（原版只有"太晚"才自动判 Miss），然后交给主程序销毁
	if judge.has_expired(current_time):
		game.apply_judgement("Break", _popup_position())
		judged = true
		game.mark_for_destroy(self)
		return


## 飘字位置：判定线上的键宽中心
func _popup_position() -> Vector3:
	var game = get_parent()
	var plane_y := TrackGeometry.ground_plane_y(_lane_first, _lane_last)
	return Vector3(_popup_center_x(game), plane_y - TrackGeometry.NOTE_PLANE_PAD, 0.0)


## 临时轨道不存在时，按键可能只覆盖部分轨道，飘字取实际绘制范围的中心。
func _popup_center_x(game) -> float:
	if not _available_lanes.is_empty():
		var last := _available_lanes.size() - 1
		var first_span := TrackGeometry.piece_world_span(_available_lanes, 0, game.lane_presence)
		var last_span := TrackGeometry.piece_world_span(_available_lanes, last, game.lane_presence)
		return (first_span.x + last_span.y) * 0.5
	return TrackGeometry.lane_center_x(_lane_first, _lane_last, game.lane_presence)
