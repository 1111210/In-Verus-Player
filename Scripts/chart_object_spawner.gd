class_name ChartObjectSpawner
extends RefCounted

## 把 ChartLoader 的内部数组转换为场景节点。GameMain 只负责会话编排。

const NOTE_SCENE: PackedScene = preload("res://Scenes/note.tscn")
const ARC_NOTE_SCENE: PackedScene = preload("res://Scenes/arc_note.tscn")
const SLIDE_NOTE_SCENE: PackedScene = preload("res://Scenes/slide_note.tscn")
const HOLD_NOTE_SCENE: PackedScene = preload("res://Scenes/hold_note.tscn")
const FORBIDDEN_NOTE_SCENE: PackedScene = preload("res://Scenes/forbidden_note.tscn")

var _game: Node3D


func _init(game: Node3D) -> void:
	_game = game


func spawn_note(time: float, lane_start: float, lane_end: float = -1.0,
		group: SpeedGroup = null) -> Node3D:
	if lane_end < 0.0:
		lane_end = lane_start
	var instance := NOTE_SCENE.instantiate()
	instance.target_time = time
	instance.lane_start = lane_start
	instance.lane_end = lane_end
	instance.speed_group = _resolve_group(group)
	instance.position = Vector3(0.0, 0.0,
		_game.z_for_time(time, instance.speed_group))
	_game.add_child(instance)
	instance.setup_lane()
	return instance


func spawn_hold(start_time: float, lane_start: float, lane_end: float, duration: float,
		group: SpeedGroup = null, duration_order: Vector2i = Vector2i.ZERO) -> Node3D:
	var instance := HOLD_NOTE_SCENE.instantiate()
	instance.lane_start = lane_start
	instance.lane_end = lane_end
	instance.head_time = start_time
	instance.tail_time = start_time + duration
	instance.speed_group = _resolve_group(group)
	instance.duration_order = duration_order
	instance.position = Vector3.ZERO
	_game.add_child(instance)
	instance.setup_lane()
	return instance


func spawn_arc(data: Array, group: SpeedGroup = null) -> Node3D:
	var instance := ARC_NOTE_SCENE.instantiate()
	instance.speed_group = _resolve_group(group)
	instance.start_time = data[0]
	instance.end_time = data[1]
	instance.key_points = data[2]
	instance.position = Vector3(0.0, TrackGeometry.SKY_PLANE_Y,
		_game.z_for_time(data[0], instance.speed_group))
	_game.add_child(instance)
	return instance


func spawn_forbidden(data: Array, group: SpeedGroup = null) -> Node3D:
	var instance := FORBIDDEN_NOTE_SCENE.instantiate()
	instance.speed_group = _resolve_group(group)
	instance.start_time = data[0]
	instance.end_time = data[1]
	instance.key_points = data[2]
	instance.position = Vector3(0.0, TrackGeometry.SKY_PLANE_Y,
		_game.z_for_time(data[0], instance.speed_group))
	_game.add_child(instance)
	return instance


func spawn_slide(data: Array, group: SpeedGroup = null) -> Node3D:
	var instance := SLIDE_NOTE_SCENE.instantiate()
	instance.target_time = data[0]
	instance.direction = data[3]
	instance.speed_group = _resolve_group(group)
	instance.scale.x = data[2]
	instance.position = Vector3(data[1], TrackGeometry.SKY_PLANE_Y,
		_game.z_for_time(data[0], instance.speed_group))
	_game.add_child(instance)
	return instance


func _resolve_group(group: SpeedGroup) -> SpeedGroup:
	return group if group != null else _game.default_speed_group
