class_name AudioPreview
extends Node

## 菜单试听播放器：管理独立播放器与单次定时器，在暂停的菜单树中仍可运行。
## 只负责按源音频时间播放一个片段并报告启停，不触碰游戏歌曲时钟。

signal active_changed(active: bool)

const AUDIO_LOADER_SCRIPT = preload("res://Scripts/audio_stream_loader.gd")

var player: AudioStreamPlayer = null
var timer: Timer = null
var _active: bool = false


func _ready() -> void:
	_ensure_nodes()


func _ensure_nodes() -> void:
	if player != null:
		return
	player = AudioStreamPlayer.new()
	player.name = "PreviewPlayer"
	player.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(player)
	player.finished.connect(_on_playback_finished)
	timer = Timer.new()
	timer.name = "PreviewTimer"
	timer.one_shot = true
	timer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(timer)
	timer.timeout.connect(_on_playback_finished)


func is_active() -> bool:
	return _active


## 切换指定路径片段的试听。流无效或片段为空时不改变现有状态；
## 已在试听时再次请求会停止，与原界面按钮语义一致。
func toggle(path: String, start_sec: float, end_sec: float) -> void:
	if not is_finite(start_sec) or not is_finite(end_sec):
		return
	var stream := AUDIO_LOADER_SCRIPT.load_stream(path)
	if stream == null:
		return
	var stream_length := stream.get_length()
	if not is_finite(stream_length) or stream_length <= 1e-6:
		return
	var from_sec := clampf(minf(start_sec, end_sec), 0.0, stream_length)
	var to_sec := clampf(maxf(start_sec, end_sec), 0.0, stream_length)
	if to_sec - from_sec <= 1e-6:
		return
	if _active:
		stop()
		return
	_ensure_nodes()
	player.stop()
	player.stream = stream
	player.pitch_scale = 1.0
	player.volume_db = 0.0
	player.play(from_sec)
	timer.start(maxf(0.01, to_sec - from_sec))
	_set_active(true)


func stop() -> void:
	if timer != null:
		timer.stop()
	if player != null:
		if player.playing:
			player.stop()
		player.stream = null
	_set_active(false)


func _on_playback_finished() -> void:
	if _active:
		stop()


func _set_active(value: bool) -> void:
	if _active == value:
		return
	_active = value
	active_changed.emit(_active)
