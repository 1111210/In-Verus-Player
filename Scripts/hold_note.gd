class_name HoldNote
extends Node3D

const GROUND_LAYOUT_SCRIPT = preload("res://Scripts/ground_lane_layout.gd")

## 地面长按：头部 + 身体。
##
## 场景里只有八个分片实体：
##  * 单轨：0.94；
##  * 左/右边界：自带边界色条；
##  * 中部：与轨道同宽。
##
## 摆放方式：按显示轨道逐条铺设身体 / 头部分片。跨轨长按覆盖的缝隙也按
## 一条轨道处理：临时轨道存在时它是完整轨道；临时轨道不存在时仍会铺一个与
## 缝隙同宽的分片，使长按保持连续。分片宽度取自当前轨道几何，因此中间四条
## 轨道淡入收拢时长按会一起收窄。
##
## 每帧再叠加"沿 z 拉伸到头尾距离"的缩放表示时长，已经判过的那一段由
## 分片着色器按世界 z 裁掉。
##
## 头部使用与单键一致的纯色色块，不随身体脱离变色。
## 单轨与多轨身体中心都是半透明白色，随脱离时长由正常白色逐渐变为淡粉红色。
##
## 判定交给专属判定器 HoldJudge。
## 多轨长按：范围内**任意一条轨道**按住即算保持，允许中途换轨 ——
## 只有"范围内没有任何轨道处于按下状态"才算一次松手。

# 头部方块在 z 方向的厚度
const HEAD_DEPTH := 0.25
# 长按身体白色中心脱离达到上限时的淡粉红色，透明度沿用中心材质的半透明值
const CENTER_ALERT_COLOR := Color(1.0, 0.7, 0.76)
# 身体中心分片的着色器
const CENTER_SHADER: Shader = preload("res://Scripts/hold_center.gdshader")
# 同图层、同跨度、同一轨道平面上的长按共用一份分片材质；
# 场景里每种源材质只复制一次，避免按物件数量复制材质。
static var _shared_materials: Dictionary = {}
# 身体中心材质也按相同条件全局共享，颜色由各分片的实例参数写入。
static var _shared_center_materials: Dictionary = {}

# 轨道范围（谱面轨道编号：0..5 与临时轨道 1.5 / 2.5 / 3.5）
var lane_start: float = 0.0
var lane_end: float = 0.0
var head_time: float = 0.0
var tail_time: float = 0.0
var speed_group: SpeedGroup = null
## 同图层、同轨道跨度内的持续时间顺序；由 ChartObjectSpawner 预计算后写入。
var duration_order := Vector2i.ZERO

var judge: HoldJudge = null

var _finished: bool = false
# 判定用的轨道状态（按住位 + 最近一次按下/抬起事件时刻）
var _lanes: HoldLaneState = null
# 自动播放：从头部起一直"按住"
var _auto_state: StateTimeline = null
# 轨道布局计算与当前分片集合
var _layout = GROUND_LAYOUT_SCRIPT.new()
# 每个分片：{ lane, body, head, body_template, head_template, body_xf, head_xf }
var _pieces: Array = []
# 本物件所在轨道的最高几何平面
var _plane_y: float = 0.0

# 只读或受控转发的旧布局字段入口，状态仍由 GroundLaneLayout 独占。
var _available_lanes: Array:
	get:
		return _layout.available_lanes
var _single_style: bool:
	get:
		return _layout.single_style
var _layout_revision: int:
	get:
		return _layout._revision
	set(value):
		_layout._revision = value

# 本物件分片材质的 render_priority 与远端裁剪阈值
var _material_priority: int = 0
var _material_far_z: float = -45.0
# 本实例用到的分片材质：同图层、同跨度、同平面的长按共享同一份
var _clip_materials: Array[ShaderMaterial] = []
# 已经写进材质的近端裁剪阈值
var _clip_near_z: float = -INF
# 已经写进中心分片的脱离进度；-1 表示分片重建后需要重新写入
var _center_progress: float = -1.0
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
	_layout.setup(lane_start, lane_end)
	_plane_y = TrackGeometry.ground_plane_y(_layout.lane_first, _layout.lane_last)
	# 长按的激活时刻用两端判定时刻
	game.schedule_activation(self, head_time, tail_time, _plane_y)
	# 头部与边条材质来自场景，按图层、跨度与所在平面共享：着色器里的 far_z 是常量，
	# 近端裁剪阈值则按本物件所在轨道的平面高度填写，见 _update_near_clip。
	var far_z := game_far_z()
	_material_far_z = far_z
	# 绘制顺序与编辑器一致：多轨长按在下、单轨长按在上；同层里跨的轨道越多越先画
	var layer: int = DrawOrder.LAYER_SINGLE_HOLD if _layout.span_count == 1 \
		else DrawOrder.LAYER_MULTI_HOLD
	var priority: int = DrawOrder.layer_priority(layer, _layout.span_count)
	_material_priority = priority
	var strip_nodes := [
		_piece_body_edge_left.get_node_or_null("Strip"),
		_piece_body_edge_right.get_node_or_null("Strip"),
		_piece_body_single.get_node_or_null("StripLeft"),
		_piece_body_single.get_node_or_null("StripRight"),
	]
	# 身体边界色条要压在半透明身体之上。仅靠深度排序时离镜头较远的那一侧
	# 会被半透明主体盖住而看不见。
	var strip_ids: Dictionary = {}
	for strip_node in strip_nodes:
		var strip := strip_node as MeshInstance3D
		if strip != null:
			strip_ids[strip.get_instance_id()] = true
	var nodes: Array = [_piece_body_single, _piece_body_middle, _piece_body_edge_left,
			_piece_body_edge_right, _piece_head_single, _piece_head_middle,
			_piece_head_edge_left, _piece_head_edge_right]
	nodes.append_array(strip_nodes)
	for piece in nodes:
		var node := piece as MeshInstance3D
		if node == null:
			continue
		var mesh: Mesh = node.mesh
		if mesh == null or not (mesh.surface_get_material(0) is ShaderMaterial):
			continue
		var source := mesh.surface_get_material(0) as ShaderMaterial
		var node_priority := priority + 1 if strip_ids.has(node.get_instance_id()) \
			else priority
		var mat := _shared_material(source, node_priority, _plane_y, far_z)
		node.material_override = mat
		if not _clip_materials.has(mat):
			_clip_materials.append(mat)
	# 临时轨道出现或消失时，跨轨长按可能在单轨与多轨分片之间切换。
	# 把可能用到的身体中心材质都在加载阶段建好，游玩中只切换引用。
	var center_templates: Array = [_piece_body_single]
	if _layout.span_count > 1:
		center_templates.append(_piece_body_middle)
	for piece in center_templates:
		var template := piece as MeshInstance3D
		var mesh: Mesh = template.mesh
		if mesh == null or not (mesh.surface_get_material(0) is ShaderMaterial):
			continue
		var source := mesh.surface_get_material(0) as ShaderMaterial
		var mat := _shared_center_material(source, _material_priority,
			_plane_y, _material_far_z)
		if not _clip_materials.has(mat):
			_clip_materials.append(mat)
	_update_near_clip(game)

	_auto_state = StateTimeline.new()
	if game.is_autoplay():
		_auto_state.record(head_time, true)
	# 判定窗口内的轨道状态：HoldLaneState 合并覆盖范围内所有轨道的按住区间，
	# 临时轨道的存在度时间线一并交给它：轨道不存在时按住不算保持。
	_lanes = HoldLaneState.new()
	if game.is_autoplay():
		_lanes.setup_single(_auto_state, _layout.lane_first, _layout.lane_last, game.lane_changes)
	else:
		_lanes.setup(game.track_keys, _layout.lane_first, _layout.lane_last, game.lane_changes)
	judge = HoldJudge.new()
	judge.setup(game.hold_tick_windows(head_time, tail_time), head_time, tail_time,
		game.beat_sec_at(head_time))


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
		get_parent().apply_judgement(entry[1], _popup_position())


## 长按的飘字位置：跨轨范围中心、地面判定线高度
func _popup_position() -> Vector3:
	var game = get_parent()
	return Vector3(_layout.popup_center_x(game.lane_presence),
		_plane_y - TrackGeometry.NOTE_PLANE_PAD, 0.0)


func game_far_z() -> float:
	return float(get_parent().NOTE_SPAWN_Z)


## 取一份共享的分片材质：源材质、render_priority 与所在平面相同的实例复用同一份。
static func _shared_material(source: ShaderMaterial, priority: int, plane_y: float,
		far_z: float) -> ShaderMaterial:
	var key := "%d|%d|%.4f" % [source.get_instance_id(), priority, plane_y]
	var cached: Variant = _shared_materials.get(key)
	if cached is ShaderMaterial:
		return cached
	var mat := source.duplicate() as ShaderMaterial
	mat.set_shader_parameter("far_z", far_z)
	mat.render_priority = priority
	_shared_materials[key] = mat
	return mat


## 取一份共享的身体中心材质：源材质、render_priority 与所在平面相同的长按复用同一份。
## 中心颜色由每个身体分片的实例参数决定。
static func _shared_center_material(source: ShaderMaterial, priority: int, plane_y: float,
		far_z: float) -> ShaderMaterial:
	var key := "%d|%d|%.4f" % [source.get_instance_id(), priority, plane_y]
	var cached: Variant = _shared_center_materials.get(key)
	if cached is ShaderMaterial:
		return cached
	var mat := ShaderMaterial.new()
	mat.shader = CENTER_SHADER
	mat.set_shader_parameter("far_z", far_z)
	mat.render_priority = priority
	_shared_center_materials[key] = mat
	return mat


## 近端裁剪：把"画面下边界所在的 z"写进本实例用到的分片材质，画面下边界之外的
## 片元直接丢弃。值只跟窗口尺寸有关，所以只在真的变了时写一次。
func _update_near_clip(game) -> void:
	var near_z: float = game.near_clip_z(_plane_y)
	if absf(near_z - _clip_near_z) < 0.0005:
		return
	_clip_near_z = near_z
	for mat in _clip_materials:
		mat.set_shader_parameter("near_z", near_z)


## 轨道摆放：按当前轨道几何为覆盖范围内的每条可用轨道铺身体 / 头部分片。
func setup_lane() -> void:
	_refresh_lane_layout(true)


func _refresh_lane_layout(force: bool) -> void:
	var game = get_parent()
	if _layout.sync(game.lane_presence, game.lane_layout_revision, force):
		_rebuild_pieces()
	else:
		_update_piece_geometry()


func _rebuild_pieces() -> void:
	for entry in _pieces:
		for key in ["body", "head"]:
			var old: MeshInstance3D = entry[key]
			if is_instance_valid(old):
				old.visible = false
				old.queue_free()
	_pieces.clear()
	_center_progress = -1.0
	if _layout.available_lanes.is_empty():
		return
	if _layout.single_style:
		_pieces.append({
			"lane": int(_layout.available_lanes[0]),
			"body": _duplicate_body(_piece_body_single),
			"head": _duplicate_piece(_piece_head_single),
			"body_template": _piece_body_single,
			"head_template": _piece_head_single,
			"body_tint": _source_tint(_piece_body_single),
		})
	else:
		for slot in _layout.available_lanes.size():
			var body_template: MeshInstance3D = _piece_body_middle
			var head_template: MeshInstance3D = _piece_head_middle
			if slot == 0:
				body_template = _piece_body_edge_left
				head_template = _piece_head_edge_left
			elif slot == _layout.available_lanes.size() - 1:
				body_template = _piece_body_edge_right
				head_template = _piece_head_edge_right
			_pieces.append({
				"lane": int(_layout.available_lanes[slot]),
				"body": _duplicate_body(body_template),
				"head": _duplicate_piece(head_template),
				"body_template": body_template,
				"head_template": head_template,
				"body_tint": _source_tint(body_template),
			})
	_update_piece_geometry()


func _duplicate_piece(template: MeshInstance3D) -> MeshInstance3D:
	var piece := template.duplicate() as MeshInstance3D
	piece.name = "Piece"
	piece.visible = true
	add_child(piece)
	return piece


## 复制身体分片，改用全局共享的中心材质，并写入本长按当前的基础颜色。
func _duplicate_body(template: MeshInstance3D) -> MeshInstance3D:
	var piece := _duplicate_piece(template)
	var mesh: Mesh = template.mesh
	if mesh != null and mesh.surface_get_material(0) is ShaderMaterial:
		var source := mesh.surface_get_material(0) as ShaderMaterial
		var material := _shared_center_material(source, _material_priority,
			_plane_y, _material_far_z)
		piece.material_override = material
		if not _clip_materials.has(material):
			_clip_materials.append(material)
			# 下一次可见帧按当前窗口尺寸补写 near_z
			_clip_near_z = -INF
		piece.set_instance_shader_parameter("center_tint", _source_tint(template))
	return piece


## 分片模板在场景里设置的着色器 tint，用作该分片动态配色的基础颜色。
func _source_tint(template: MeshInstance3D) -> Color:
	var mesh: Mesh = template.mesh
	if mesh == null:
		return Color.WHITE
	var source = mesh.surface_get_material(0)
	if source is ShaderMaterial:
		var value = (source as ShaderMaterial).get_shader_parameter("tint")
		if value is Color:
			return value
	return Color.WHITE


func _update_piece_geometry() -> void:
	var game = get_parent()
	var presence: float = game.lane_presence
	var duration_shift := Vector3(
		0.0, DrawOrder.hold_duration_y_offset(duration_order), 0.0)
	for slot in _pieces.size():
		var entry: Dictionary = _pieces[slot]
		var lane := int(entry["lane"])
		var body_template: MeshInstance3D = entry["body_template"]
		var head_template: MeshInstance3D = entry["head_template"]
		var body_xf: Transform3D = _layout.transform_for(body_template, lane, slot, presence)
		var head_xf: Transform3D = _layout.transform_for(head_template, lane, slot, presence)
		# render_priority 已决定图层与轨道跨度；这里只补同跨度的持续时间顺序。
		# 偏移小于一个优先级档位，不会越过相邻图层或相邻跨度。
		body_xf.origin += duration_shift
		head_xf.origin += duration_shift
		entry["body_xf"] = body_xf
		entry["head_xf"] = head_xf


func covers_lane(track: int) -> bool:
	return track >= _layout.lane_first and track <= _layout.lane_last


## 本物件贡献的判定数量：开头点击 1 个 + 每个 tick 1 个
func judgement_point_count() -> int:
	if judge == null:
		return 1
	return judge.judgement_point_count()


func _process(_delta: float) -> void:
	var game = get_parent()
	if _finished:
		return
	if not _layout.is_current(game.lane_layout_revision):
		_refresh_lane_layout(false)
	var now: float = game.song_position_sec

	# 可见性优先：整条长按的 z 范围与可视范围不相交时，跳过每帧分片变换更新
	#
	if game.view_due(visible, _view_phase):
		# 长按实际画出来的那一段 = [clamp(now, head, tail), tail]，
		# 而且中段折点可能比两端更靠近/更远离判定线 —— 直接按这段取 z 范围
		#
		var z_range: Vector2 = game.z_range_of_samples(
			clampf(now, head_time, tail_time), tail_time, speed_group)
		visible = not _layout.available_lanes.is_empty() \
			and game.in_view(z_range.x, z_range.y, _plane_y)
	if visible:
		_update_near_clip(game)
		_update_pieces(game)

	# --- 判定 ---
	var popup := _popup_position()
	# 自动播放：输入被忽略、没人会派发按键，开头点击直接按"正好命中"补一次
	if game.is_autoplay() and not judge.head_judged and now >= head_time:
		for entry in judge.on_press(head_time):
			game.apply_judgement(entry[1], popup)
	for entry in judge.step(now, _lanes):
		game.apply_judgement(entry[1], popup)

	# 长按走到末端才结束显示：判定点可以更早全部落定，身体仍要保留到 tail_time。
	# 极短长按的开头点击窗口可能比末端更晚结束，因此还要等判定器收尾。
	if not _finished and now >= tail_time and judge.is_finished():
		_finished = true
		for entry in judge.finish(now, _lanes):
			game.apply_judgement(entry[1], popup)
		game.mark_for_destroy(self)
		return


## 每帧只叠加 z：身体沿 z 拉伸到头尾距离，头部贴在头部时刻。
##
## 持续型物件按**时间**裁剪：只显示尚未经过的区间，与编辑器演示视图一致。
## 世界 z 只负责空间定位。反向流速下"时间还没到"
## 的一段落在判定线靠近镜头的一侧也能正常显示。
func _update_pieces(game) -> void:
	var now: float = game.song_position_sec
	_update_center_color(now)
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
	# 头部方块也按时间裁剪：头部时刻之后隐藏
	var show_head: bool = now <= head_time
	for entry in _pieces:
		var body_xf: Transform3D = entry["body_xf"]
		var head_xf: Transform3D = entry["head_xf"]
		(entry["body"] as MeshInstance3D).transform = body_xf * body_z
		(entry["head"] as MeshInstance3D).transform = head_xf * head_z
		(entry["head"] as MeshInstance3D).visible = show_head


## 长按身体的白色中心随脱离时长由正常白色逐渐变为淡粉红色。
## 脱离进度来自 HoldJudge：按住或还没到判定线时为 0；未按住时从开头或最近一次
## 松手起计时，经过开头时刻的一拍时长达到上限。
func _update_center_color(now: float) -> void:
	if judge == null:
		return
	var progress: float = judge.release_progress_at(now, _lanes)
	if progress == _center_progress:
		return
	_center_progress = progress
	for entry in _pieces:
		var body := entry["body"] as MeshInstance3D
		var base: Color = entry["body_tint"]
		body.set_instance_shader_parameter("center_tint", _center_color(base, progress))


func _center_color(base: Color, progress: float) -> Color:
	var target := Color(CENTER_ALERT_COLOR.r, CENTER_ALERT_COLOR.g,
		CENTER_ALERT_COLOR.b, base.a)
	return base.lerp(target, progress)
