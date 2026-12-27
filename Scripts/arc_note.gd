# arc_note.gd
class_name ArcNote
extends Node3D

## 空域。判定由类别级的 SkyDetachJudge 统一推进：脱离时长、罚时和 tick 结算
## 都由它按鼠标事件时间维护，本类负责画面、可见性、配色，以及把新落定的判定交给
## 计分与飘字。tick 时间窗由 GameMain.sky_tick_windows() 按开头时刻半拍切分。
## 每个物件的合规位置由 ArcJudge.legal_state() 定义：空域在判定带内，禁区取反。
## 判定带比画面飘带略宽（原版 SkyArea 的 0.02 归一化余量，见 ArcJudge.judge_band()）。
##
## 禁区物件直接继承本类：判定带向内缩 0.02，合规位置取反，并使用红色系贴图与配色。
## 配色随所属类别的脱离进度变化：脱离时长为 0 时用基础色，达到脱离上限时用
## 脱离色，中间线性过渡。同一类别的所有物件共用这一个进度，全屏同步变化，还没到
## 判定线的物件也一样。罚时恢复阶段脱离时长逐渐回落，颜色也随之逐渐恢复。

const SKY_SHADER: Shader = preload("res://Scripts/sky_region.gdshader")
# 不透明边线的宽度：判定线厚度（0.04）的两倍。边线以飘带边界为中心向两侧各铺一半。
const EDGE_WIDTH := 0.08
# 空域 / 禁区飘带的填充透明度（0.3 = 不透明度 0.7）。
# 滑键渐变尾端也取这个值，空中物件的淡色区域因此保持一致。
const FILL_ALPHA := 0.3
# 同图层的空域或禁区共用一份飘带材质：图层决定 render_priority，
# tint 与近端裁剪阈值按类别统一写入。
static var _shared_region_materials: Dictionary = {}
# 各图层共享材质已经写入的 tint，同类别物件不必重复设置同一颜色。
static var _shared_region_tints: Dictionary = {}

@onready var mesh_instance = $RegionMesh

# 所属速度组
var speed_group: SpeedGroup = null

# Arc 自身的属性
var start_time: float
var end_time: float
var key_points: Array # [ [时间点, 左边界, 右边界,插值], ... ]
# 判定数据：本物件的判定带、tick 时间窗与结算结果
var judge: ArcJudge = null
var _finished: bool = false

# 脱离时长为 0 与达到脱离上限时的颜色，中间按类别脱离进度插值
var color_base := Color(0.7, 0.5, 1.0, FILL_ALPHA)
var color_detached := Color(1.0, 0.15, 0.72, FILL_ALPHA)
# 本物件所在图层
var note_layer: int = -1

# 持续型物件的显示规则：**时间已经过去的部分不显示**。
# 做法：网格**一次建好**覆盖整条飘带，顶点色里编码该顶点的采样时刻
# 每帧只做两件事 ——
#  1) 整块网格沿 z 刚性平移；
#  2) 把"当前时刻"写进分片的 now_norm 实例参数，着色器按顶点时刻丢掉已经过去的那一段。
# 这样既不必每帧重建网格，
# 也不会依赖世界 z 来判断"过没过"。
var _mesh_ref_time: float = INF
# 归一化用：整条飘带的时长
var _mesh_span: float = 1.0
# 已经写进材质的近端裁剪阈值；窗口尺寸变化时才重写
var _clip_near_z: float = -INF
# 隔帧计算的相位
var _view_phase: int = 0
# 已经应用过的天空缩放与飘带颜色，只在真的变化时写节点与材质
var _applied_sky_scale: float = -1.0
var _applied_tint: Color = Color(-1.0, -1.0, -1.0, -1.0)


func _ready():
	var game = get_parent()
	_view_phase = game.view_phase()
	# 激活时刻按两端判定时刻算
	game.schedule_activation(self, start_time, end_time, TrackGeometry.SKY_PLANE_Y)
	if note_layer < 0:
		note_layer = DrawOrder.LAYER_REGION           # 默认：空域层
	# 同类飘带共用一份材质；now_norm 按物件写入实例参数，见 _update_clip。
	var mat := _shared_region_material()
	if is_instance_valid(mesh_instance):
		mesh_instance.material_override = mat
	change_mesh_color(color_base.lerp(color_detached,
		game.sky_detach_ratio(uses_forbidden_detach())))
	_update_near_clip(game)              # 整条飘带都在空域平面上
	# 判定器要先建好：网格构建要用它维护的飘带几何（judge.boundaries_at）
	if judge == null:
		judge = ArcJudge.new()        # 空域用基类；禁区在子类里先装好 ForbiddenJudge
	judge.setup(game.sky_tick_windows(start_time, end_time), start_time, end_time,
		key_points, game.sky_margin_world(), band_margin_sign())
	_build_mesh()                        # 网格只在这里建一次
	# 飘带网格按未缩放的谱面坐标建好，节点 x 再按天空合法区的比例放大
	_apply_sky_scale(game)


func _process(_delta):
	var game = get_parent()
	if _finished:
		return
	var current_time: float = game.song_position_sec
	# 类别级判定器已经在主循环里按鼠标事件时间推进；这里取走新落定的判定。
	for entry in judge.take_new_verdicts():
		game.apply_judgement(entry[1], _popup_position(int(entry[0])))
	# 天空合法区随轨道总宽度缩放：飘带整体按同一比例横向放大，
	# 判定仍用未缩放的谱面坐标（光标也换算到同一套坐标里）。
	_apply_sky_scale(game)

	# 可见性优先：整条飘带的 z 范围与可视范围不相交就直接跳过。
	# z 范围用"当前时刻 -> 结束"这一段算，因为时间过去的部分本来就不显示。
	# 可见时每帧算；远在轨道之外时隔帧算。
	if game.view_due(visible, _view_phase):
		# 还没显示的那一段 = [max(now, start), end]；中段折点可能比
		# 两端更靠近/更远离判定线，必须一起算，否则会被误判成不可见
		var z_range: Vector2 = game.z_range_of_samples(maxf(current_time, start_time),
			end_time, speed_group)
		visible = game.in_view(z_range.x, z_range.y, TrackGeometry.SKY_PLANE_Y)
	if visible:
		_update_clip(game, current_time)

	var ratio: float = game.sky_detach_ratio(uses_forbidden_detach())
	change_mesh_color(color_base.lerp(color_detached, ratio))

	# 判定结束：收尾剩余判定点并回收
	if not _finished and current_time >= end_time:
		_finished = true
		if not judge.is_finished():
			# 正常路径由 SkyDetachJudge 在物件结束边界落定全部 tick，这里只作兜底。
			judge.force_break_unjudged()
			for entry in judge.take_new_verdicts():
				game.apply_judgement(entry[1], _popup_position(int(entry[0])))
		game.mark_for_destroy(self)
		return


## ------------------------------------------------------------------ 判定接口
## 判定带余量的方向：空域向外扩（+1），禁区向内缩（-1，见 ForbiddenNote）
func band_margin_sign() -> float:
	return 1.0


## 本物件取用的类别脱离计时：空域取空域计时，禁区取禁区计时（见 ForbiddenNote）。
func uses_forbidden_detach() -> bool:
	return false


## 判定点的飘字位置：该 tick 窗口结束时刻的判定带在空域判定线上的中点。
## 判定带是未缩放的谱面坐标，飘字落回世界坐标时乘上天空缩放。
func _popup_position(index: int) -> Vector3:
	var game = get_parent()
	var band := judge.judge_band(float(judge.tick_ends[index]))
	return Vector3((band.x + band.y) * 0.5 * game.sky_scale(),
		TrackGeometry.SKY_PLANE_Y, 0.0)


func is_judged() -> bool:
	return _finished


## 本物件贡献的判定数量
func judgement_point_count() -> int:
	if judge == null:
		return 0
	return judge.judgement_point_count()


# 采样时刻 = 关键点+ 流速段边界。
# 两类折点之间轨迹是严格直线，因此构建出的飘带保持**精确**几何。
# 起始/结束两条边一定在列表里。
func _sample_times() -> PackedFloat64Array:
	var times := PackedFloat64Array()
	times.append(start_time)
	if speed_group != null:
		for cut in speed_group.segment_starts_between(start_time, end_time):
			times.append(cut)
	for kp in key_points:
		var t := float(kp[0])
		if t > start_time + 1e-9 and t < end_time - 1e-9:
			times.append(t)
	times.append(end_time)
	times.sort()
	var out := PackedFloat64Array()
	for t in times:
		if out.is_empty() or absf(out[out.size() - 1] - t) > 1e-9:
			out.append(t)
	return out


## 采样时刻 -> 顶点色编码。
## 着色器解码是 (R*255*256 + G*255)/65535；编码/解码都是线性映射，
## 于是两个顶点之间插值出来的时刻也是线性的 —— 裁剪边界和重建网格一样准。
## border = true 时把 B 通道写成 1，着色器据此把这一片画成不透明边线。
func time_code(t: float, border: bool = false) -> Color:
	var n := clampf((t - start_time) / _mesh_span, 0.0, 1.0)
	var code := int(round(n * 65535.0))
	return Color(float(code >> 8) / 255.0, float(code & 255) / 255.0,
		1.0 if border else 0.0, 1.0)


## 一条四边形：t0 时刻的左/右两个角 + t1 时刻的左/右两个角
func _add_quad(tool: SurfaceTool, a0: Vector3, b0: Vector3, a1: Vector3, b1: Vector3,
		c0: Color, c1: Color) -> void:
	tool.set_color(c0)
	tool.add_vertex(a0)
	tool.add_vertex(b0)
	tool.set_color(c1)
	tool.add_vertex(a1)
	tool.add_vertex(a1)
	tool.set_color(c0)
	tool.add_vertex(b0)
	tool.set_color(c1)
	tool.add_vertex(b1)


## 建网格：一次覆盖整条飘带 [start, end]
func _build_mesh() -> void:
	if not is_instance_valid(mesh_instance):
		print("RegionMesh node not found inside region scene!")
		return
	var game = get_parent()
	_mesh_ref_time = start_time
	_mesh_span = maxf(0.0001, end_time - start_time)
	var times := _sample_times()
	var surface_tool := SurfaceTool.new()
	surface_tool.begin(Mesh.PRIMITIVE_TRIANGLES)

	for i in range(times.size() - 1):
		var t0: float = times[i]
		var t1: float = times[i + 1]
		var bounds0 := get_boundaries_at_time(t0)
		var bounds1 := get_boundaries_at_time(t1)
		var z0: float = game.z_from_scroll_ms(game.scroll_ms(_mesh_ref_time, t0, speed_group))
		var z1: float = game.z_from_scroll_ms(game.scroll_ms(_mesh_ref_time, t1, speed_group))

		var c0 := time_code(t0)
		var c1 := time_code(t1)
		var left0 := Vector3(bounds0.x, 0.0, z0)
		var right0 := Vector3(bounds0.y, 0.0, z0)
		var left1 := Vector3(bounds1.x, 0.0, z1)
		var right1 := Vector3(bounds1.y, 0.0, z1)
		_add_quad(surface_tool, left0, right0, left1, right1, c0, c1)

		# 左右两条不透明边线：以边界为中心向两侧各铺一半宽度，总宽不超过本段宽度的 0.45
		var w0: float = minf(EDGE_WIDTH, (bounds0.y - bounds0.x) * 0.45)
		var w1: float = minf(EDGE_WIDTH, (bounds1.y - bounds1.x) * 0.45)
		var edge0 := time_code(t0, true)
		var edge1 := time_code(t1, true)
		_add_quad(surface_tool,
			left0 - Vector3(w0 * 0.5, 0.0, 0.0), left0 + Vector3(w0 * 0.5, 0.0, 0.0),
			left1 - Vector3(w1 * 0.5, 0.0, 0.0), left1 + Vector3(w1 * 0.5, 0.0, 0.0), edge0, edge1)
		_add_quad(surface_tool,
			right0 - Vector3(w0 * 0.5, 0.0, 0.0), right0 + Vector3(w0 * 0.5, 0.0, 0.0),
			right1 - Vector3(w1 * 0.5, 0.0, 0.0), right1 + Vector3(w1 * 0.5, 0.0, 0.0), edge0, edge1)

	surface_tool.generate_normals()
	mesh_instance.mesh = surface_tool.commit()


## 每帧只更新：整块网格沿 z 的刚性平移 + 分片的"当前时刻"归一化实例参数。
## z(now, t) = z(ref, t) + z(now, ref)，所以平移是精确的。
func _update_clip(game, now: float) -> void:
	position.z = game.z_for_time(_mesh_ref_time, speed_group)
	_update_near_clip(game)
	if is_instance_valid(mesh_instance):
		mesh_instance.set_instance_shader_parameter("now_norm",
			(now - start_time) / _mesh_span)


func change_mesh_color(color):
	if color == _applied_tint:
		return
	_applied_tint = color
	if _shared_region_tints.get(note_layer) == color:
		return
	var mat = mesh_instance.material_override
	if mat is ShaderMaterial:
		mat.set_shader_parameter("tint", color)
		_shared_region_tints[note_layer] = color
	elif mat is StandardMaterial3D:
		mat.albedo_color = color


## 飘带节点按天空合法区缩放。缩放只在轨道布局变化时改，避免每帧写节点变换。
func _apply_sky_scale(game) -> void:
	var sky: float = game.sky_scale()
	if absf(sky - _applied_sky_scale) <= 1e-9:
		return
	_applied_sky_scale = sky
	scale.x = sky


## 取本图层共享的飘带材质；首次创建时写入该类别的基础色与绘制顺序。
func _shared_region_material() -> ShaderMaterial:
	var cached: Variant = _shared_region_materials.get(note_layer)
	if cached is ShaderMaterial:
		return cached
	var material := ShaderMaterial.new()
	material.shader = SKY_SHADER
	material.set_shader_parameter("tint", color_base)
	material.set_shader_parameter("far_z", float(get_parent().NOTE_SPAWN_Z))
	material.render_priority = DrawOrder.layer_priority(note_layer)
	_shared_region_materials[note_layer] = material
	_shared_region_tints[note_layer] = color_base
	return material


## 近端裁剪：把"画面下边界所在的 z"写进材质，画面下边界之外的片元直接丢弃。
## 飘带只有一种平面，窗口尺寸变化时值才会变，所以只在真的变了时写。
func _update_near_clip(game) -> void:
	var near_z: float = game.near_clip_z(TrackGeometry.SKY_PLANE_Y)
	if absf(near_z - _clip_near_z) < 0.0005:
		return
	_clip_near_z = near_z
	var mat = mesh_instance.material_override if is_instance_valid(mesh_instance) else null
	if mat is ShaderMaterial:
		(mat as ShaderMaterial).set_shader_parameter("near_z", near_z)


## 飘带在各时刻的左右边界（世界坐标）—— 网格构建用，几何都由 ArcJudge 维护
func get_boundaries_at_time(time: float) -> Vector2:
	return judge.boundaries_at(time)
