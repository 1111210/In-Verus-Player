# arc_note.gd
class_name ArcNote
extends Node3D

## 空域。判定用 ArcJudge：每半拍一个判定点（tick），
## "保持"状态 = 鼠标停在判定带之内。判定带比画面上的飘带**略宽**
## （原版 SkyArea 的 0.02 归一化余量，见 ArcJudge.judge_band()）。
## 判定点只有一个 tick 序列，到点即判，只剩两档：
##  连段仍在（`_tfA`）-> Exact+，断连 / 强制 Miss 期 -> Break。
## 与长按不同：没有开头点击判定。
##
## 连崩状态机是**每个物件独立**的，由手指位置驱动（见 SkyChain / ArcJudge）。
## 本类负责画面（位置、可见性、配色）、把鼠标进/出判定带写进时间线，并每帧推进判定。
##
## 禁区物件直接继承本类：判定完全一致，只是把"保持"取反
## （判定带向内缩 0.02，与空域恰好相反），并使用红色系贴图与配色。

const CLIP_SHADER: Shader = preload("res://Scripts/clip_behind_line.gdshader")
# 不透明边线的宽度：判定线厚度（0.04）的两倍
const EDGE_WIDTH := 0.08
# 空域 / 禁区飘带的填充透明度（0.3 = 不透明度 0.7）。
# 滑键渐变尾端也取这个值，空中物件的淡色区域因此保持一致。
const FILL_ALPHA := 0.3

@onready var mesh_instance = $RegionMesh

# 所属速度组
var speed_group: SpeedGroup = null

# Arc 自身的属性
var start_time: float
var end_time: float
var key_points: Array # [ [时间点, 左边界, 右边界,插值], ... ]
# 判定：判定点到点即判，状态源 = 鼠标进/出判定带的时间线
var judge: ArcJudge = null
var _state: StateTimeline = null
var _finished: bool = false

# 画面上"安全 / 危险"两种颜色
var color_safe := Color(0.7, 0.5, 1.0, FILL_ALPHA)
var color_danger := Color(0.7, 0.5, 1.0, FILL_ALPHA)
# 本物件所在图层
var note_layer: int = -1

# 持续型物件的显示规则：**时间已经过去的部分不显示**。
# 做法：网格**一次建好**覆盖整条飘带，顶点色里编码该顶点的采样时刻
# 每帧只做两件事 ——
#  1) 整块网格沿 z 刚性平移；
#  2) 把"当前时刻"写进材质的 now_norm，着色器按顶点时刻丢掉已经过去的那一段。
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
	# 材质只建一次：重建网格时不会丢掉当前的高亮颜色状态。
	# 着色器里丢掉世界 z > 0 的片元 = 只画"还没判到"的那一段：
	# 判定线之后的部分不显示，也不需要每帧重建网格。
	var mat := ShaderMaterial.new()
	mat.shader = CLIP_SHADER
	mat.set_shader_parameter("tint", color_safe)
	mat.set_shader_parameter("far_z", float(get_parent().NOTE_SPAWN_Z))
	# 空域 / 禁区要画不透明边线：顶点色 B 通道标记边线片元
	mat.set_shader_parameter("draw_edges", true)
	if note_layer < 0:
		note_layer = DrawOrder.LAYER_REGION           # 默认：空域层
	mat.render_priority = DrawOrder.layer_priority(note_layer)
	_applied_tint = color_safe
	if is_instance_valid(mesh_instance):
		mesh_instance.material_override = mat
	_update_near_clip(game)              # 整条飘带都在空域平面上
	if is_instance_valid(mesh_instance):
		(mesh_instance.material_override as ShaderMaterial).set_shader_parameter("now_norm", -1.0)
	# 判定器要先建好：网格构建要用它维护的飘带几何（judge.boundaries_at）
	if judge == null:
		judge = ArcJudge.new()        # 空域用基类；禁区在子类里先装好 ForbiddenJudge
	judge.setup(game.judgement_ticks(start_time, end_time), start_time, end_time,
		key_points, game.sky_margin_world(), band_margin_sign())
	_build_mesh()                        # 网格只在这里建一次
	# 飘带网格按未缩放的谱面坐标建好，节点 x 再按天空合法区的比例放大
	_apply_sky_scale(game)
	_state = StateTimeline.new()
	if game.is_autoplay():
		_state.record(start_time, true)      # 自动播放：一直视为"保持"


func _process(_delta):
	var game = get_parent()
	if _finished:
		return
	var current_time: float = game.song_position_sec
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

	# --- 判定：状态源 = 鼠标进/出判定带的时间线（连崩状态机每个物件独立）---
	var cursor_x: float = game.sky_cursor_x()
	var inside := judge.is_inside(cursor_x, current_time)
	for entry in judge.step(current_time, _state):
		game.apply_judgement(entry[1], _popup_position(int(entry[0])))
	if game.is_autoplay():
		change_mesh_color(color_safe)        # 自动播放恒为"安全"配色
	elif current_time < start_time:
		# 还没到判定线：不参与判定，用"接近中"的配色
		#
		change_mesh_color(_approach_color(inside))
	else:
		change_mesh_color(color_danger if judge.danger_state(inside) else color_safe)

	# 判定结束：收尾剩余判定点并回收
	if not _finished and current_time >= end_time:
		_finished = true
		for entry in judge.finish(current_time, _state):
			game.apply_judgement(entry[1], _popup_position(int(entry[0])))
		game.mark_for_destroy(self)
		return


## ------------------------------------------------------------------ 判定接口
## 判定带余量的方向：空域向外扩（+1），禁区向内缩（-1，见 ForbiddenNote）
func band_margin_sign() -> float:
	return 1.0


## 判定点的飘字位置：该判定点时刻的判定带在空域判定线上的中点。
## 判定带是未缩放的谱面坐标，飘字落回世界坐标时乘上天空缩放。
func _popup_position(index: int) -> Vector3:
	var game = get_parent()
	var band := judge.judge_band(float(judge.ticks[index]))
	return Vector3((band.x + band.y) * 0.5 * game.sky_scale(),
		TrackGeometry.SKY_PLANE_Y, 0.0)


## ------------------------------------------------------------------ 判定器接口
## 主程序每帧把当前光标位置送过来（**只做逐帧采样**，不做帧内线性插值估计）：
## 逻辑迭代率可以开到上千 Hz，一帧内的位移远小于判定带宽度，插值估计已无意义。
## 采样结果写进状态时间线，判定机与连崩状态机都按这些逐帧跳变积分。
func sample_mouse(time: float, cursor_x: float) -> void:
	var game = get_parent()
	if _finished or game.is_autoplay():
		return                       # 自动播放恒为保持，不接受鼠标状态
	_state.record(time, judge.held_state(judge.is_inside(cursor_x, time)))


func is_judged() -> bool:
	return _finished


## 本物件贡献的判定数量
func judgement_point_count() -> int:
	if judge == null:
		return 0
	return judge.judgement_point_count()


## 物件还没到判定线时的配色：一律安全色。
## 那一段飘带不参与判定 —— 玩家还没有"保持 / 躲避"的义务，
## 而且此时区域边界还没有意义，按鼠标位置着色只会先闪危险色干扰玩家。
func _approach_color(_inside: bool) -> Color:
	return color_safe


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

		# 左右两条不透明边线：紧贴边界向内侧铺窄条，宽度不超过本段宽度的一半
		var w0: float = minf(EDGE_WIDTH, (bounds0.y - bounds0.x) * 0.45)
		var w1: float = minf(EDGE_WIDTH, (bounds1.y - bounds1.x) * 0.45)
		var edge0 := time_code(t0, true)
		var edge1 := time_code(t1, true)
		_add_quad(surface_tool,
			left0, left0 + Vector3(w0, 0.0, 0.0),
			left1, left1 + Vector3(w1, 0.0, 0.0), edge0, edge1)
		_add_quad(surface_tool,
			right0 - Vector3(w0, 0.0, 0.0), right0,
			right1 - Vector3(w1, 0.0, 0.0), right1, edge0, edge1)

	surface_tool.generate_normals()
	mesh_instance.mesh = surface_tool.commit()


## 每帧只更新：整块网格沿 z 的刚性平移 + 材质的"当前时刻"归一化值。
## z(now, t) = z(ref, t) + z(now, ref)，所以平移是精确的。
func _update_clip(game, now: float) -> void:
	position.z = game.z_for_time(_mesh_ref_time, speed_group)
	_update_near_clip(game)
	var mat = mesh_instance.material_override if is_instance_valid(mesh_instance) else null
	if mat is ShaderMaterial:
		(mat as ShaderMaterial).set_shader_parameter("now_norm", (now - start_time) / _mesh_span)


func change_mesh_color(color):
	if color == _applied_tint:
		return
	_applied_tint = color
	var mat = mesh_instance.material_override
	if mat is ShaderMaterial:
		mat.set_shader_parameter("tint", color)
	elif mat is StandardMaterial3D:
		mat.albedo_color = color


## 飘带节点按天空合法区缩放。缩放只在轨道布局变化时改，避免每帧写节点变换。
func _apply_sky_scale(game) -> void:
	var sky: float = game.sky_scale()
	if absf(sky - _applied_sky_scale) <= 1e-9:
		return
	_applied_sky_scale = sky
	scale.x = sky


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
