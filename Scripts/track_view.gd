extends RefCounted

## 轨道面板、按键光效、判定线与摄像头的摆放。
## 只把临时轨道存在度换算成节点变换，不持有会话状态；存在度、布局版本与
## 天空缩放仍由 GameMain 维护。

var camera: Camera3D = null
var sky_cursor = null

var _track_nodes: Array = []
var _track_lights: Array = []
var _temp_track_nodes: Array = []
var _temp_track_lights: Array = []
var _judgement_line: MeshInstance3D = null
var _sky_line: MeshInstance3D = null
var _side_lines: Array = []

var _camera_home: Transform3D
# 摄像头后退所围绕的参考点：地面判定线中点。
# 沿"参考点 -> 基准机位"的射线后退时，该点在画面里的投影位置保持不变。
var _camera_focus: Vector3 = Vector3.ZERO
# 已经写进天空合法区与天空判定线的面板宽度比例，只在变化时更新光标范围
var _applied_board_scale: float = 1.0


## 收集场景节点并记下摄像头的基准变换。
func setup(game: Node3D) -> void:
	camera = game.get_node("Camera3D") as Camera3D
	sky_cursor = game.get_node("SkyCursor")
	_track_nodes = []
	_track_lights = []
	for i in TrackGeometry.LANE_COUNT:
		_track_nodes.append(game.get_node_or_null("Tracks/Track%d" % i))
		_track_lights.append(game.get_node_or_null("Tracks/TrackLit%d" % i))
	_temp_track_nodes = []
	_temp_track_lights = []
	for slot in TrackGeometry.TEMP_DISPLAY_INDEXES.size():
		_temp_track_nodes.append(game.get_node_or_null("Tracks/TrackTemp%d" % slot))
		_temp_track_lights.append(game.get_node_or_null("Tracks/TrackLitTemp%d" % slot))
	_judgement_line = game.get_node_or_null("Tracks/JudgementLine")
	_sky_line = game.get_node_or_null("Tracks/SkyJudgementLine")
	_side_lines = [
		game.get_node_or_null("Tracks/SideJudgementLine0"),
		game.get_node_or_null("Tracks/SideJudgementLine5"),
	]
	# 鼠标可达范围以这里为准；临时轨道出现时按轨道总宽度同比放大
	sky_cursor.set_range(TrackGeometry.SKY_MIN_X, TrackGeometry.SKY_MAX_X)
	# 光标与天空判定线一起落在天空平面上。判定线是稍厚的盒子，让顶面贴住平面
	sky_cursor.position.y = TrackGeometry.SKY_PLANE_Y
	if is_instance_valid(_sky_line):
		var sky_mesh := _sky_line.mesh as BoxMesh
		var sky_thickness: float = sky_mesh.size.y if sky_mesh != null else 0.0
		_sky_line.position.y = TrackGeometry.SKY_PLANE_Y - sky_thickness * 0.5
	_camera_home = camera.transform
	# 后退参考点取地面判定线中点：沿这条射线后退时判定线在画面里不动
	_camera_focus = Vector3.ZERO
	if is_instance_valid(_judgement_line):
		_camera_focus = _judgement_line.global_position
	_applied_board_scale = 1.0


## 按存在度摆放全部轨道视觉。返回摄像头是否移动过，近端裁剪缓存据此作废。
func apply(presence: float) -> bool:
	_apply_tracks(presence)
	_apply_temp_tracks(presence)
	_apply_judgement_lines(presence)
	return _apply_camera(presence)


## 按当前存在度摆放轨道面板与按键光效：六条常驻轨道的横向宽度都是 1，
## 中间四条的缝隙（临时轨道）随存在度从 0.1 张到 1；外侧倾斜轨绕 z 轴
## 转 30°，按坡面长度放大，投影后仍是 1 宽，内侧边缘始终贴着中间轨道，
## 跟着一起向外张开。
func _apply_tracks(presence: float) -> void:
	for lane in TrackGeometry.LANE_COUNT:
		if lane >= _track_nodes.size():
			continue
		var display_index: int = int(TrackGeometry.PERMANENT_DISPLAY_INDEXES[lane])
		var center := TrackGeometry.lane_center(display_index, presence)
		var width := TrackGeometry.lane_width(display_index, presence)
		var rotation_deg := float(TrackGeometry.TRACKS_ROTATION[lane])
		# 面板网格都是 1 宽；倾斜轨按坡面长度拉长，投影到 x 轴正好是轨道宽度
		var scale_x := width / cos(deg_to_rad(rotation_deg))
		var y := float(TrackGeometry.TRACK_BOARD_Y[lane])
		var track = _track_nodes[lane]
		if is_instance_valid(track):
			track.position = Vector3(center, y, TrackGeometry.TRACK_BOARD_Z)
			track.rotation = Vector3(0.0, 0.0, deg_to_rad(rotation_deg))
			track.scale = Vector3(scale_x, 1.0, 1.0)
		var light = _track_lights[lane]
		if is_instance_valid(light):
			light.position = Vector3(center, y + 0.002, TrackGeometry.TRACK_BOARD_Z)
			light.rotation = Vector3(0.0, 0.0, deg_to_rad(rotation_deg))
			light.scale = Vector3(scale_x, 1.0, 1.0)


## 三条临时轨道：实体按存在度从摄像机后方滑到轨道面板位置，并逐渐变得不透明；
## 完全不存在时隐藏。按键光效只改变 x 宽度，z 位置与亮度始终与常驻轨道一致。
func _apply_temp_tracks(presence: float) -> void:
	var track_z := TrackGeometry.temp_track_z(presence)
	var track_transparency := TrackGeometry.temp_track_transparency(presence)
	var track_visible := presence > TrackGeometry.TEMP_LANE_EPSILON
	for slot in TrackGeometry.TEMP_DISPLAY_INDEXES.size():
		var display_index: int = int(TrackGeometry.TEMP_DISPLAY_INDEXES[slot])
		var center := TrackGeometry.lane_center(display_index, presence)
		var width := TrackGeometry.lane_width(display_index, presence)
		var y := TrackGeometry.temp_track_y()
		var track = _temp_track_nodes[slot]
		if is_instance_valid(track):
			track.visible = track_visible
			track.transparency = track_transparency
			track.position = Vector3(center, y, track_z)
			track.scale = Vector3(width, 1.0, 1.0)
		var light = _temp_track_lights[slot]
		if is_instance_valid(light):
			if not track_visible:
				light.visible = false
			light.position = Vector3(center, y + 0.002, TrackGeometry.TRACK_BOARD_Z)
			light.scale = Vector3(width, 1.0, 1.0)


## 判定线跟着轨道几何走：中间横线按中间四条轨道的总宽度伸缩，
## 两侧斜线贴在倾斜轨的坡面上，同样跟着一起移动与伸缩。
func _apply_judgement_lines(presence: float) -> void:
	if is_instance_valid(_judgement_line):
		var mesh := _judgement_line.mesh as BoxMesh
		var mesh_width: float = mesh.size.x if mesh != null else 1.0
		# 判定线比中间轨道总宽多出约 0.7，两端压在外侧倾斜轨下面
		var width := TrackGeometry.middle_span(presence) + 0.7
		_judgement_line.scale = Vector3(width / maxf(0.001, mesh_width), 1.0, 1.0)
	for side in _side_lines.size():
		var line = _side_lines[side]
		if not is_instance_valid(line):
			continue
		var lane := 0 if side == 0 else TrackGeometry.LANE_COUNT - 1
		var direction := -1.0 if side == 0 else 1.0
		# 斜线沿坡面铺满一条倾斜轨：中心取坡面中点，长度取坡面长度
		line.position = Vector3(TrackGeometry.outer_center(direction, presence),
			float(TrackGeometry.TRACK_BOARD_Y[lane]), 0.0)
		line.rotation = Vector3(0.0, 0.0,
			deg_to_rad(float(TrackGeometry.TRACKS_ROTATION[lane])))
		var mesh := line.mesh as BoxMesh
		var mesh_width: float = mesh.size.x if mesh != null else 1.0
		line.scale = Vector3(float(TrackGeometry.TRACKS_SCALE[lane])
			/ maxf(0.001, mesh_width), 1.0, 1.0)


## 轨道总宽度变化后重新摆放摄像头与天空相关元素：
## 摄像头沿"地面判定线中点 -> 基准机位"的射线后退：判定线中点在画面里的
## 投影位置保持不变；到判定线中点的视线深度与轨道总宽度按同一比例放大；
## 天空合法区与天空判定线按同一比例放大，光标保留原来的归一化位置。
func _apply_camera(presence: float) -> bool:
	var board_scale := TrackGeometry.board_width_scale(presence)
	var moved := false
	var target := _camera_focus + (_camera_home.origin - _camera_focus) * board_scale
	if not camera.position.is_equal_approx(target):
		camera.position = target
		moved = true
	if absf(board_scale - _applied_board_scale) > 1e-9:
		_applied_board_scale = board_scale
		sky_cursor.set_range(-TrackGeometry.SKY_MAX_X * board_scale,
			TrackGeometry.SKY_MAX_X * board_scale)
	if is_instance_valid(_sky_line):
		_sky_line.scale = Vector3(board_scale, 1.0, 1.0)
	return moved


## 点亮或熄灭某条显示轨道的按键指示。
func set_light(display_index: int, on: bool) -> void:
	var light := light_of(display_index)
	if is_instance_valid(light):
		light.visible = on


## 某条显示轨道的按键指示节点：常驻轨道与临时轨道各有一份。
func light_of(display_index: int) -> MeshInstance3D:
	var temp_slot: int = TrackGeometry.TEMP_DISPLAY_INDEXES.find(display_index)
	if temp_slot >= 0:
		if temp_slot >= _temp_track_lights.size():
			return null
		return _temp_track_lights[temp_slot]
	var permanent_slot: int = TrackGeometry.permanent_index_of(display_index)
	if permanent_slot < 0 or permanent_slot >= _track_lights.size():
		return null
	return _track_lights[permanent_slot]


## 全部熄灭。
func clear_lights() -> void:
	for light in _track_lights:
		if is_instance_valid(light):
			light.visible = false
	for light in _temp_track_lights:
		if is_instance_valid(light):
			light.visible = false
