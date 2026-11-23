# sky_cursor.gd
extends Node3D

## 天空光标的输入侧：维护两个横向位置。
## 判定位置始终落在合法区内，供空域、禁区与滑键使用；
## 实际位置不夹取，用来画线框指针，指出鼠标真正到了哪里。
## 判定一律使用谱面横坐标（合法区映射为 0..1 再线性换算到谱面），
## 与临时轨道出现度无关；min_x/max_x 只决定世界坐标下的视觉位置与宽度。
## 事件路径按判定位置的谱面坐标记录，交给 GameMain 还原成帧内子样本。

# 光标的移动范围（世界 x）：由 GameMain 按 TrackGeometry 的天空合法区赋值。
# 临时轨道出现时合法区随轨道总宽度放大，光标的范围与位置跟着同比例放大，
# 它对应的谱面横坐标保持不变。
var min_x: float = -3.325
var max_x: float = 3.325

# 鼠标灵敏度：任意正浮点数，1.0 为默认手感。
var sensitivity: float = 1.0

# 实际位置的归一化横坐标：0..1 是合法区，不设边界，可以超出屏幕任意移动。
# 判定位置 = clamp(实际位置)，因此鼠标在界外往回移动时，
# 判定位置会停在边界上，直到实际位置重新进入合法区才跟着移动。
var actual_norm: float = 0.5

# 线框指针的世界轮廓，与当前实心棱柱在当前实例缩放下的轮廓一致：
# 底边 0.4 宽、沿 z 长 1.2，底边压在判定线上。
const OUTLINE_HALF_WIDTH := 0.2
const OUTLINE_LENGTH := 1.2
# 线框的带宽；抬高一点避开实心棱柱的顶面。
const OUTLINE_BAND := 0.012
const OUTLINE_LIFT := 0.03

# 本帧的事件路径（谱面横坐标）：第 0 个是第一个事件之前的基准位置，
# 之后每个元素是一个鼠标事件结束时的判定位置。GameMain 每帧取走一次。
var _motion: PackedFloat64Array = PackedFloat64Array()

# 每帧最多保留的路径段数。8 kHz 鼠标在一帧里可能上报上百个点，
# 而帧内时刻本来就是按事件序号均匀分配的估计值，抽稀到这么多段不会损失可用信息。
const MAX_MOTION_SEGMENTS := 24

# 实际位置的线框指针：实心指针出界时显示，位置跟着实际位置走。
var _outline: MeshInstance3D = null


func _ready():
	# 注意：这里不捕获鼠标 —— 开始界面需要鼠标自由；
	# 进入游戏时，GameMain 将鼠标模式设为 MOUSE_MODE_CAPTURED。
	if absf(max_x - min_x) > 1e-9:
		actual_norm = inverse_lerp(min_x, max_x, position.x)
	_build_outline()


func _input(event):
	# 我们只关心鼠标移动事件
	if event is InputEventMouseMotion:
		if _motion.is_empty():
			_motion.append(judge_chart_x())
		# event.relative.x 是本次事件的横向移动量。
		# 实际位置不设边界，判定位置由它夹取得到。
		var width: float = maxf(1.0, get_viewport().get_visible_rect().size.x)
		actual_norm += (event.relative.x / width) * 2.0 * sensitivity
		position.x = lerpf(min_x, max_x, judge_norm())
		_motion.append(judge_chart_x())
		_update_outline()


## 实心指针的位置：实际位置夹在合法区内的结果。
func judge_norm() -> float:
	return clampf(actual_norm, 0.0, 1.0)


## 判定位置的谱面横坐标：合法区 0..1 线性映射到谱面范围，与临时轨道无关。
func judge_chart_x() -> float:
	return lerpf(TrackGeometry.SKY_MIN_X, TrackGeometry.SKY_MAX_X, judge_norm())


## 新一局开始：把实际位置收回当前判定位置，丢掉上一局残留的越界量。
func snap_actual_to_judge() -> void:
	var normalized: float = 0.5
	if absf(max_x - min_x) > 1e-9:
		normalized = clampf(inverse_lerp(min_x, max_x, position.x), 0.0, 1.0)
	actual_norm = normalized
	_update_outline()


## 取走本帧的事件路径并清空。返回的数组可能为空（这一帧没有鼠标移动）。
func take_motion() -> PackedFloat64Array:
	var out: PackedFloat64Array = _motion
	_motion = PackedFloat64Array()
	var segments: int = out.size() - 1
	if segments <= MAX_MOTION_SEGMENTS:
		return out
	# 等间隔抽稀：保留基准、每个步长上的位置与最后一个位置。
	# 时间戳本来就按事件序号均匀分配，抽稀后仍然对应同一套估计方式。
	var stride: int = int(ceil(float(segments) / float(MAX_MOTION_SEGMENTS)))
	var reduced: PackedFloat64Array = PackedFloat64Array()
	reduced.append(out[0])
	var index: int = stride
	while index < segments:
		reduced.append(out[index])
		index += stride
	reduced.append(out[segments])
	return reduced


## 丢弃尚未取走的事件路径。开局与暂停恢复时调用，避免把上一段状态带进新的一段。
func clear_motion() -> void:
	_motion.clear()


## 更新可达范围：光标保留原来在合法区里的相对位置，
## 因此轨道宽度变化时光标不会在谱面上横向漂移。
func set_range(new_min: float, new_max: float) -> void:
	var normalized: float = 0.5
	if absf(max_x - min_x) > 1e-9:
		normalized = clampf(inverse_lerp(min_x, max_x, position.x), 0.0, 1.0)
	min_x = new_min
	max_x = new_max
	position.x = lerpf(min_x, max_x, normalized)
	_update_outline()


## 线框指针：形状与实心棱柱同轮廓，位置跟实际位置，出界时才显示。
func _update_outline() -> void:
	if _outline == null:
		return
	var inside: bool = actual_norm >= 0.0 and actual_norm <= 1.0
	_outline.visible = not inside
	if not inside:
		_outline.global_position = Vector3(lerpf(min_x, max_x, actual_norm),
			global_position.y + OUTLINE_LIFT, 0.0)


## 建一次线框网格：三段细四边形拼成三角形边框，躺在天空平面上。
func _build_outline() -> void:
	var points: Array[Vector2] = [
		Vector2(-OUTLINE_HALF_WIDTH, 0.0),
		Vector2(OUTLINE_HALF_WIDTH, 0.0),
		Vector2(0.0, -OUTLINE_LENGTH),
	]
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in points.size():
		var a: Vector2 = points[i]
		var b: Vector2 = points[(i + 1) % points.size()]
		var direction: Vector2 = (b - a).normalized()
		var offset: Vector2 = Vector2(-direction.y, direction.x) * (OUTLINE_BAND * 0.5)
		var a0 := Vector3(a.x - offset.x, 0.0, a.y - offset.y)
		var a1 := Vector3(a.x + offset.x, 0.0, a.y + offset.y)
		var b0 := Vector3(b.x - offset.x, 0.0, b.y - offset.y)
		var b1 := Vector3(b.x + offset.x, 0.0, b.y + offset.y)
		tool.add_vertex(a0)
		tool.add_vertex(a1)
		tool.add_vertex(b1)
		tool.add_vertex(a0)
		tool.add_vertex(b1)
		tool.add_vertex(b0)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color(1.0, 1.0, 1.0, 0.95)
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.render_priority = 1
	_outline = MeshInstance3D.new()
	_outline.name = "Outline"
	_outline.mesh = tool.commit()
	_outline.material_override = material
	_outline.top_level = true
	_outline.visible = false
	add_child(_outline)
	_update_outline()
