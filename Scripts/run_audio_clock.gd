class_name RunAudioClock
extends RefCounted

## 单局歌曲时钟与音频跟随的唯一所有者。管理音频延迟、倍速、片段截停、启动等待、
## 卡顿回退和帧内精确时间锚点；模式切换、结束条件与界面仍由 GameMain 决定。

const CLOCK_EXTRAPOLATION_LIMIT := 0.25
const TIME_UNITS = preload("res://Scripts/time_units.gd")

var position_sec: float = 0.0
var rate: float = 1.0
var chart_latency_sec: float = 0.0
var silent_clock: bool = false
var song_end_chart_time: float = 0.0
var song_finished: bool = false
var song_finished_at: float = -INF
var song_finished_seen: bool = false
var audio_start_delay_remaining: float = 0.0
var audio_clip_start_sec: float = 0.0
var audio_clip_end_sec: float = 0.0
var audio_trim_manual: bool = false
var audio_clock: float = -INF
var audio_stall: float = 0.0

var _player: AudioStreamPlayer = null
var _clock_anchor_sec: float = 0.0
var _clock_anchor_usec: int = 0
var _clock_anchor_valid: bool = false
var _clock_last_advance: float = 0.05


## 绑定场景中的音乐播放器，并接管音频自然结束信号。重复绑定同一节点不重复连接。
func bind_player(player: AudioStreamPlayer) -> void:
	if _player != null and _player != player \
			and _player.finished.is_connected(_on_player_finished):
		_player.finished.disconnect(_on_player_finished)
	_player = player
	if player != null and not player.finished.is_connected(_on_player_finished):
		player.finished.connect(_on_player_finished)


## 按有效音频片段与延迟开始一局。返回固定的谱面时钟起点。
## allow_manual_trim 为 false 时（测试会话）关闭按谱面收尾截断音频。
func start_run(player: AudioStreamPlayer, stream: AudioStream, start_chart_sec: float,
		rate_value: float, latency_sec: float, clip_start_sec: float,
		active_audio_end_sec: float, allow_manual_trim: bool) -> float:
	bind_player(player)
	rate = rate_value
	chart_latency_sec = latency_sec
	_player.stream_paused = false
	_player.stream = stream
	# 倍速练习：音高与速度一起变化，音频流位置也按该倍率推进
	_player.pitch_scale = rate
	silent_clock = stream == null
	var stream_length := 0.0 if stream == null else maxf(0.0, stream.get_length())
	var clip_end := minf(active_audio_end_sec, stream_length)
	audio_clip_start_sec = clip_start_sec
	audio_clip_end_sec = clip_end
	audio_trim_manual = stream != null and allow_manual_trim \
		and clip_end < stream_length - 1e-4
	song_end_chart_time = 0.0 if stream == null else active_audio_end_sec
	song_finished = silent_clock or clip_end <= clip_start_sec + TIME_UNITS.EPS_SEC
	song_finished_at = -INF
	song_finished_seen = song_finished
	audio_start_delay_remaining = 0.0
	audio_clock = -INF
	audio_stall = 0.0
	position_sec = _begin_audio(start_chart_sec)
	anchor_now()
	return position_sec


## 推进到下一帧：先处理延迟起播与练习片段截停，再跟随音频位置；
## 无法继续跟随时按倍速推进自己的时钟，避免因音频异常整局停住。
func advance(delta: float) -> void:
	var waiting_for_audio := audio_start_delay_remaining > 0.0
	if waiting_for_audio:
		audio_start_delay_remaining = maxf(
			0.0, audio_start_delay_remaining - delta * rate)
		if audio_start_delay_remaining <= 0.0:
			waiting_for_audio = false
			_player.stream_paused = false
			audio_clock = -INF
			audio_stall = 0.0
	var follow_audio := not silent_clock and not waiting_for_audio
	if follow_audio and audio_trim_manual and _player.playing:
		if _player.get_playback_position() >= audio_clip_end_sec - 1e-4:
			_player.stop()
			song_finished = true
			if not song_finished_seen:
				song_finished_seen = true
				song_finished_at = audio_clip_end_sec - chart_latency_sec
			follow_audio = false
	if follow_audio:
		var playback: float = _player.get_playback_position() - chart_latency_sec
		if _player.playing and playback + 0.05 >= position_sec:
			if playback > audio_clock + 1e-4:
				audio_clock = playback
				audio_stall = 0.0
			else:
				audio_stall += delta
			if audio_stall > 0.5:
				follow_audio = false
			else:
				position_sec = playback
		else:
			follow_audio = false
	if silent_clock or waiting_for_audio or not follow_audio:
		position_sec += delta * rate
	anchor_now()
	if song_finished and not song_finished_seen:
		song_finished_seen = true
		song_finished_at = position_sec


func pause_audio() -> void:
	if _player != null:
		_player.stream_paused = true


## 恢复倒计时结束后恢复音频。是否仍处于延迟等待由当前剩余等待量决定。
func resume_after_pause() -> void:
	if _player != null:
		_player.stream_paused = audio_start_delay_remaining > 0.0
	audio_clock = -INF
	audio_stall = 0.0


func stop() -> void:
	audio_start_delay_remaining = 0.0
	if _player != null:
		_player.stream_paused = false
		_player.stop()


## 音频自然结束信号到达时，记录谱面时钟上的结束时刻。
func _on_player_finished() -> void:
	notify_player_finished()


func notify_player_finished() -> void:
	song_finished = true
	song_finished_seen = true
	song_finished_at = position_sec


## 用当前歌曲时刻重新锚定精确时钟。
func anchor_now() -> void:
	var advance_sec := position_sec - _clock_anchor_sec
	if _clock_anchor_valid and advance_sec > 0.0:
		_clock_last_advance = clampf(
			advance_sec, 0.001, CLOCK_EXTRAPOLATION_LIMIT)
	_clock_anchor_sec = position_sec
	_clock_anchor_usec = Time.get_ticks_usec()
	_clock_anchor_valid = true


## 帧内任意时刻的歌曲时刻：锚点加单调时钟外推，按倍率换算并限制在两个上界内。
func now_sec() -> float:
	if not _clock_anchor_valid:
		return position_sec
	var elapsed := float(Time.get_ticks_usec() - _clock_anchor_usec) * 1e-6
	return _clock_anchor_sec + clampf(
		elapsed * rate, 0.0, _clock_last_advance)


func _begin_audio(start_chart: float) -> float:
	if silent_clock or audio_clip_end_sec <= audio_clip_start_sec + TIME_UNITS.EPS_SEC:
		song_finished = true
		return start_chart
	var start_position := start_chart + chart_latency_sec
	if start_position >= audio_clip_start_sec - TIME_UNITS.EPS_SEC:
		if start_position >= audio_clip_end_sec - TIME_UNITS.EPS_SEC:
			# 有效音频在谱面开始前已经播完，歌曲侧等到谱面时钟到达流末端。
			song_finished = true
			return start_chart
		_player.play()
		_player.seek(start_position)
		return start_chart
	# 目标播放位置还在音频片段起点之前：先停在片段起点，等谱面时钟到达起点减延迟。
	_player.play()
	_player.seek(audio_clip_start_sec)
	_player.stream_paused = true
	audio_start_delay_remaining = audio_clip_start_sec - start_position
	return start_chart
