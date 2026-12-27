class_name BarLines
extends MeshInstance3D

const RUN_RULES_SCRIPT = preload("res://Scripts/run_rules.gd")

## 小节线：像「没有判定的物件」一样逐条管理 —— 位置用 GameMain 的时间→z 映射
## 算，可见性用同一套判断，只画落在轨道范围内的部分。
## 速度固定为恒 1 倍（恒等速度组）：小节线是节拍网格，不随谱面的流速设定变速。
##
## 线条横贯整块轨道面板：中间四条平铺轨道上是水平线，到了外侧两条倾斜轨上
## 跟着坡面抬高，所以最左 / 最右两条轨道上也看得见；缝隙与临时轨道照常覆盖。
##
## 屏幕上的粗细取判定线的一半：世界厚度随视线深度线性增大，
## 屏幕粗细与轨道宽度按同一个透视比例收缩，远处不会显得更粗。
## 网格每帧按当前时刻重建。

# 轨道远端到判定线的滚动毫秒
var span_ms: float = RUN_RULES_SCRIPT.DEFAULT_SCROLL_SPAN_MS
var timing: TimingMap = null

# 判定线在 z 方向的厚度：小节线在判定线处的世界厚度取它的一半
const JUDGEMENT_LINE_THICKNESS := 0.04
const THICKNESS_RATIO := 0.5
# 线条高出轨道面板表面的高度
var line_y: float = 0.002
# 透明度（0 = 不透明，1 = 完全透明）
const TRANSPARENCY := 0.6

var _immediate: ImmediateMesh = null
# 恒 1 倍速：小节线不看谱面的速度组
var _identity_group: SpeedGroup = SpeedGroup.identity()
# 透视深度换算用的摄像机；场景里始终是同一台
var _camera: Camera3D = null
# 网格重建次数
var rebuild_count: int = 0


func _ready() -> void:
	_camera = get_viewport().get_camera_3d()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	# 轨道面板、临时轨道与按键高光都是透明物体：小节线用更高的渲染优先级，
	# 保证画在它们之上，在缝隙 / 临时轨道上不会被盖住。
	mat.render_priority = 1
	material_override = mat
	transparency = TRANSPARENCY
	_immediate = ImmediateMesh.new()
	mesh = _immediate


func _process(_delta: float) -> void:
	if timing == null or _immediate == null:
		return
	var parent := get_parent()
	_rebuild(parent, parent.lane_presence)


## 某处沿画面深度方向的距离（摄像机前方为正）
func _depth_of(z: float) -> float:
	if _camera == null:
		_camera = get_viewport().get_camera_3d()
		if _camera == null:
			return 1.0
	var view := _camera.global_transform.affine_inverse() * Vector3(0.0, line_y, z)
	return maxf(0.001, -view.z)


func _rebuild(parent, presence: float) -> void:
	rebuild_count += 1
	var now: float = parent.song_position_sec
	# 恒 1 倍速：可视时间窗口就是「轨道远端 → 判定线」对应的那一整段
	var lead_sec := span_ms / 1000.0
	var times := timing.bar_lines_between(now, now + lead_sec)
	# 世界厚度随距离线性增大：屏幕粗细与轨道宽度同一个透视比例，
	# 远处的小节线因此和轨道一起收细，不会显得比近处更粗。
	var reference_depth := _depth_of(0.0)
	var base_thickness := JUDGEMENT_LINE_THICKNESS * THICKNESS_RATIO
	# 外侧倾斜轨的内缘与整块面板的外缘：线条在两者之间跟着坡面抬起
	var inner: float = TrackGeometry.middle_span(presence) * 0.5 \
		- TrackGeometry.OUTER_SEAM_OVERLAP
	var outer: float = TrackGeometry.board_half_width(presence)
	var y_inner := line_y
	var y_outer := line_y + TrackGeometry.board_surface_y(outer, presence)
	_immediate.clear_surfaces()
	var started := false
	for t in times:
		# 与物件同一套映射：判定时刻为 t 的物件此刻在 z；恒 1 倍速
		var z: float = parent.z_for_time(t, _identity_group)
		# 与物件同一套可见性判断：只在轨道范围内出现
		if not parent.in_view(z, z, line_y):
			continue
		var depth: float = base_thickness * _depth_of(z) / reference_depth
		var z0 := z - depth * 0.5
		var z1 := z + depth * 0.5
		if not started:
			_immediate.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
			started = true
		_add_segment(-outer, y_outer, -inner, y_inner, z0, z1)
		_add_segment(-inner, y_inner, inner, y_inner, z0, z1)
		_add_segment(inner, y_inner, outer, y_outer, z0, z1)
	if started:
		_immediate.surface_end()
	position.z = 0.0


## 一条横跨 [x0, x1]、两端高度 y0 / y1 的小节线，厚度沿 z 方向
func _add_segment(x0: float, y0: float, x1: float, y1: float, z0: float, z1: float) -> void:
	_immediate.surface_add_vertex(Vector3(x0, y0, z0))
	_immediate.surface_add_vertex(Vector3(x1, y1, z0))
	_immediate.surface_add_vertex(Vector3(x0, y0, z1))
	_immediate.surface_add_vertex(Vector3(x0, y0, z1))
	_immediate.surface_add_vertex(Vector3(x1, y1, z0))
	_immediate.surface_add_vertex(Vector3(x1, y1, z1))
