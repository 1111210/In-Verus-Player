# game_main.gd
extends Node3D

## 会话编排：模式状态机、歌曲时钟、输入派发、坐标换算、计分与物件生命周期。
## 轨道视觉交给 TrackView，物件调度与活动表交给 NoteScheduler。

@onready var music_player = $MusicPlayer
@onready var score_display = $ScoreOverlay
@onready var sky_cursor = $SkyCursor
@onready var ui: GameUI = $UI
@onready var camera: Camera3D = $Camera3D

# 游戏内的当前时间
var song_position_sec: float = 0.0
# 计分用的"半倍权重"整数累加：Exact+/Exact = 2、Near = 1、Break = 0。
# 分数只在需要时由 score_value() 用一次除法算出，逐次累加的浮点误差
# 因此完全不存在 —— 任意物量下的结果都与手算逐位一致。
const SCORE_UNITS := {"Exact+": 2, "Exact": 2, "Near": 1, "Break": 0}
var score_units: int = 0
var judge_point_count: int = 0
# 判定窗口统一收敛到 TapJudge，见 Scripts/judges/tap_judge.gd
# 物件下落的起点 = 轨道最远端：物件在这里出现，不会再浮在轨道尽头之外
const NOTE_SPAWN_Z := TrackGeometry.TRACK_FAR_Z
# 轨道远端对应的滚动毫秒基准（基本流速 1.0、倍速 1.0 时）
const DEFAULT_SCROLL_SPAN_MS = 1250.0
# 预加载JudgementDisplay场景
const JUDGEMENT_DISPLAY_SCENE = preload("res://Scenes/judgement_display.tscn")
const TRACK_VIEW_SCRIPT = preload("res://Scripts/track_view.gd")
const NOTE_SCHEDULER_SCRIPT = preload("res://Scripts/note_scheduler.gd")
# 长按 / 空域的判定点间隔：每半拍一个 tick（原版 _pb 的 T = 60000/BPM × 0.5 ms）
const HOLD_INTERVAL_BEATS = 0.5
# 进入游戏后先跑这么久的预备时间
const LEAD_IN_SECONDS = 3.0
# 返回游戏前的固定倒计时
const PAUSE_COUNTDOWN_SECONDS := 3.0
# 空域 / 禁区判定带的横向余量（归一化 0..1）—— 原版 `_VD._LEA = 0.02f`。
# 空域把判定带向外扩这么多，禁区则向内缩同样多（"与空域恰好相反"）。
const SKY_MARGIN_NORM := 0.02
# 近端裁剪的安全余量：z 越大越靠近镜头，所以这里**加**一个正数
# = 阈值再往镜头方向让一点 = 少裁一点、更安全。
const NEAR_CLIP_SAFETY := 0.02
# 远处物件的隔帧计算：判定必须每帧跑，但"位置 + 可见性"可以隔几帧算一次。
# 大谱面里绝大多数物件都远在轨道之外，这一项能省掉一大半每帧遍历开销；
# 已经可见的物件仍然每帧都算。
const VIEW_UPDATE_STRIDE := 3
# 一倍得分基准：满分 1e8 按**本谱面的总判定数量**均分
const TOTAL_SCORE := 100000000.0
# 倍速练习的计分指数：最终分数 = 当前计分规则 × 倍率^0.6
const PRACTICE_SCORE_EXPONENT := 0.6

# ---------------------------------------------------------------- 绘制顺序
## 9 条显示轨道对应的输入动作，下标与 TrackGeometry 的显示轨道下标一致。
## 临时轨道 1.5 / 2.5 / 3.5 依次使用 z / x / c。
const DISPLAY_ACTIONS = [
	"ground_track_0_press",
	"ground_track_1_press",
	"ground_track_1_5_press",
	"ground_track_2_press",
	"ground_track_2_5_press",
	"ground_track_3_press",
	"ground_track_3_5_press",
	"ground_track_4_press",
	"ground_track_5_press",
]


# --- 运行状态 ---
enum Mode { MENU, PLAYING, PAUSED, RESULT }
var mode: int = Mode.MENU
# 音频延迟：正数让谱面落后音频，负数让音频落后谱面。
# 这里表示系统播放通道的真实时间延迟，设置值不随倍速变化；
# 换算成谱面时间时按 practice_rate 放大。
var chart_delay_ms: float = 0.0
# 基本流速倍率：1.0 = 默认速度；数值越大，物件从轨道尽头到判定线的时间越短
var speed_multiplier: float = 1.0
# 倍速练习倍率：音频与谱面时钟按该倍率推进，物件在屏幕上的移动速度保持不变
var practice_rate: float = 1.0
# 鼠标灵敏度：任意正浮点数，1.0 = 默认手感
var mouse_sensitivity: float = 1.0
# 播放器音频延迟（系统播放通道延迟，真实时间）换算成谱面时间后的值
var chart_latency_sec: float = 0.0
# 当前这一局使用的谱面
var chart_info: Dictionary = {}
var _pending_chart: Dictionary = {}
var _last_note_time: float = 0.0
var chart_note_count: int = 0
# 三条临时轨道的淡入 / 淡出时间线（空 = 全程 6K）
var lane_changes: LaneChangeTimeline = null
# 当前时刻临时轨道的存在度 0..1：0 = 不存在，1 = 完全出现
var lane_presence: float = 0.0
# 轨道布局版本：存在度变化时递增，物件据此重建 / 更新分片
var lane_layout_revision: int = 0
# --- 轨道总宽度带来的整体缩放 ---
# 当前天空合法区相对基础值的比例
var _sky_scale: float = 1.0
# 轨道面板、按键光效、判定线与摄像头的摆放
var _track_view = null
# 判定飘字节点池：动画结束后隐藏并复用
var _popup_pool: Array = []
# 结算统计
var counts := {"Exact+": 0, "Exact": 0, "Near": 0, "Break": 0}
# 自动播放：忽略输入、不捕捉鼠标，所有判定点自动 Exact+
var autoplay: bool = false
var _first_note_time: float = 0.0
var _silent_clock: bool = false
# 音频时钟的两帧状态：用来发现"播放位置不动了"
var _audio_clock: float = -INF
var _audio_stall: float = 0.0
# 负音频延迟时，音频正式播放前需要等待的谱面时间
var _audio_start_delay_remaining: float = 0.0
# 歌曲是否自然播放完毕；无音频的谱面由 _silent_clock 视为歌曲侧已完成
var _song_finished: bool = false

# --- 帧内精确时间 ---
# song_position_sec 每帧只在 _process 里更新一次，而输入事件是在"下一帧的帧首"派发的，
# 那一刻读到的还是上一帧写入的值。直接拿它当时间戳，判定时间会系统性偏早最多一帧
# 这里采用"锚点 + 单调时钟外推"：
#  * 每帧 _process 更新完歌曲时钟后重新锚定 (歌曲时刻, 单调微秒)；
#  * 帧内任意时刻用 song_time_now() 取"按真实流逝时间算出来的"歌曲时刻，
#  分辨率到微秒级、与帧率无关。
# 外推量完全由实际流逝的时间决定。
# 安全阀：长时间卡顿 / 挂起时不让外推跑得离锚点太远。
const CLOCK_EXTRAPOLATION_LIMIT := 0.25
var _clock_anchor_sec: float = 0.0
var _clock_anchor_usec: int = 0
var _clock_anchor_valid: bool = false
# 上一帧歌曲时钟实际推进了多少秒 —— 作为帧内外推的上界
#
var _clock_last_advance: float = 0.05


# ----------------------------------------------------------------------------
# 谱面数据全部来自 ChartLoader 解析的编辑器 JSON：
# 字段 taps / holds / regions / forbiddens /
# slides / speed_groups / timing 统一由 _chart_list() 取出。
# ----------------------------------------------------------------------------

# 速度组：由谱面的 speed_groups 段构建
var speed_groups: Dictionary = {}
var default_speed_group: SpeedGroup = null
# 轨道按键时间线：StateTimeline × 9（6 条常驻轨道 + 3 条临时轨道）
var track_keys: Array = []
# BPM / 小节
var timing: TimingMap = null
# 小节线节点
var bar_lines: BarLines = null
# 轨道远端对应的滚动毫秒（谱面时间）；倍速练习时按 practice_rate 放大，
# 使物件在屏幕上的真实移动速度不随倍速变化
var scroll_span_ms: float = DEFAULT_SCROLL_SPAN_MS
var _z_near_cache: Dictionary = {}
var _spawner: ChartObjectSpawner = null
# 物件激活队列、待销毁队列与活动物件表
var _notes = null

func _ready():
	# 主循环同时驱动输入泵与渲染：把帧率上限设到屏幕当前刷新率，
	# 帧率越高，鼠标事件被泵入与派发的频率越高。
	# Godot 只能读到当前显示模式的刷新率，读不到显示器支持的全部模式；查不到时退回 240。
	var refresh_rate: float = DisplayServer.screen_get_refresh_rate()
	if is_finite(refresh_rate) and refresh_rate >= 1.0:
		Engine.max_fps = int(round(refresh_rate))
	else:
		Engine.max_fps = 240
	# 鼠标逐事件上报：关闭输入累积，一帧内可以拿到多个 InputEventMouseMotion。
	# SkyCursor 记录它们的路径，GameMain 再把路径还原成帧内子样本。
	Input.use_accumulated_input = false
	_spawner = ChartObjectSpawner.new(self)
	_notes = NOTE_SCHEDULER_SCRIPT.new()
	music_player.process_mode = Node.PROCESS_MODE_ALWAYS
	track_keys = []
	for i in TrackGeometry.DISPLAY_LANE_COUNT:
		track_keys.append(StateTimeline.new())
	# 轨道面板、按键指示、判定线与摄像头基准由 TrackView 统一摆放
	_track_view = TRACK_VIEW_SCRIPT.new()
	_track_view.setup(self)
	# 先建好默认速度组与空的 timing：菜单阶段的小节线 / 位置换算都依赖它们
	_build_speed_groups()
	# 菜单阶段三条临时轨道不存在，轨道面板按基线几何摆放
	_apply_track_visuals()
	# 物件不在这里生成：等玩家选好谱面、按下开始之后再建
	_build_bar_lines()
	# 开始界面：先不播放音乐，等玩家选好谱面并按开始
	ui.process_mode = Node.PROCESS_MODE_ALWAYS
	ui.chart_selected.connect(_on_chart_selected)
	ui.start_pressed.connect(_on_start_pressed)
	ui.retry_pressed.connect(_on_retry_pressed)
	ui.menu_pressed.connect(_on_menu_pressed)
	ui.pause_requested.connect(_pause_game)
	ui.resume_requested.connect(_on_resume_requested)
	ui.resume_countdown_finished.connect(_on_resume_countdown_finished)
	ui.show_menu()
	ui.set_hint("")
	music_player.stop()
	music_player.finished.connect(_on_music_finished)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	mode = Mode.MENU
	get_tree().paused = true          # 菜单阶段冻结 3D 世界

# ---------------------------------------------------------------- 开始 / 结算
## 选择谱面：只做解析与展示，真正开始要按"开始游戏"
func _on_chart_selected(path: String) -> void:
	var loader := ChartLoader.new()
	loader.set_sky_range(TrackGeometry.SKY_MIN_X, TrackGeometry.SKY_MAX_X)
	var loaded := loader.load_file(path)
	if loaded.is_empty():
		_pending_chart = {}
		ui.set_chart_info("加载失败：%s" % loader.last_error, false)
		return
	_pending_chart = loaded
	var meta: Dictionary = loaded.get("metadata", {})
	var audio_path := str(loaded.get("audio_path", ""))
	ui.set_chart_info("%s — %s  ［%s %s］\n%d 个物件，%s" % [
		str(meta.get("title", "未命名曲目")),
		str(meta.get("artist", "未知歌手")),
		str(meta.get("difficulty_name", "")),
		str(meta.get("difficulty_level", "")),
		int(loaded.get("note_count", 0)),
		("音频：" + audio_path.get_file()) if not audio_path.is_empty() else "⚠ 未找到音频文件",
	], true)
	if not loader.last_error.is_empty():
		ui.set_hint("提示：" + loader.last_error)


func _on_start_pressed(new_chart_delay_ms: float, speed: float,
		new_practice_rate: float, new_mouse_sensitivity: float) -> void:
	chart_delay_ms = clampf(new_chart_delay_ms, -5000.0, 5000.0)
	speed_multiplier = maxf(0.05, speed)
	practice_rate = clampf(new_practice_rate,
		GameUI.PRACTICE_RATE_MIN, GameUI.PRACTICE_RATE_MAX)
	# 输入框已经校验过；这里再防一次，非法值保留上一局的设置
	if is_finite(new_mouse_sensitivity) and new_mouse_sensitivity > 0.0:
		mouse_sensitivity = new_mouse_sensitivity
	if _pending_chart.is_empty():
		ui.set_hint("还没有选择谱面。")
		return
	chart_info = _pending_chart
	_start_run()


func _on_retry_pressed() -> void:
	_start_run()


func _on_menu_pressed() -> void:
	mode = Mode.MENU
	_audio_start_delay_remaining = 0.0
	music_player.stream_paused = false
	music_player.stop()
	lane_changes = null
	_update_lane_layout(true)
	ui.show_menu()
	score_display.hide_hud()
	_clear_track_lights()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	get_tree().paused = true


## 开始一局：应用设置 -> 重建物件 -> 从"首个物件前 3 秒"开始播放
func _start_run() -> void:
	if chart_info.is_empty():
		# 没有谱面就没得打：留在菜单，提示先去选一份 JSON
		ui.set_hint("还没有谱面。")
		ui.show_menu()
		get_tree().paused = true
		return
	get_tree().paused = false
	autoplay = ui.autoplay_enabled()
	practice_rate = clampf(practice_rate,
		GameUI.PRACTICE_RATE_MIN, GameUI.PRACTICE_RATE_MAX)
	_clear_objects()
	# 上一局的按键跳变必须清掉：新一局的时钟会退回到开头，StateTimeline.record() 会把
	# 更早的时间戳当成"时间倒流"整条丢弃，而长按判定仍然会查到上一局的按键
	# —— 表现就是"重开一局后完全不按也能拿 Exact+"。
	for history in track_keys:
		history.clear()
	# 输入端状态复位：上一局的待派发按键不能带进新的一局
	_pending_presses.clear()
	# 鼠标事件路径同样复位：新一局不继承上一局的位置与灵敏度
	sky_cursor.sensitivity = mouse_sensitivity
	sky_cursor.snap_actual_to_judge()
	sky_cursor.clear_motion()
	_skip_swipe_frame = true
	_clear_track_lights()
	scroll_span_ms = DEFAULT_SCROLL_SPAN_MS * practice_rate / maxf(0.05, speed_multiplier)
	# 谱面 timing.offset_ms 已经算进物件时间，它是音频流内的偏移：
	# 倍速播放时源时间不变，真实耗时按 1/rate 变化，不能再乘倍速。
	# 系统播放通道延迟是真实时间，设置值不变，换算成谱面时间时按倍速放大。
	chart_latency_sec = chart_delay_ms / 1000.0 * practice_rate
	_build_speed_groups()
	# ChartLoader 已经算好谱面边界；物件的活跃窗口直接使用这份结果。
	_first_note_time = float(chart_info.get("first_time", 0.0))
	_last_note_time = maxf(float(chart_info.get("last_time", 0.0)), _first_note_time)
	song_position_sec = _first_note_time - LEAD_IN_SECONDS
	lane_changes = LaneChangeTimeline.new(_chart_list("lane_changes"))
	_update_lane_layout(true)
	_build_notes()
	if bar_lines != null:
		bar_lines.timing = timing
		bar_lines.span_ms = scroll_span_ms
	score_units = 0
	counts = {"Exact+": 0, "Exact": 0, "Near": 0, "Break": 0}
	score_display.reset()
	chart_note_count = int(chart_info.get("note_count", 0))
	# 音频：按谱面记录的音频文件加载；谱面没带音频就用静默时钟
	music_player.stream_paused = false
	var stream := _load_audio(str(chart_info.get("audio_path", "")))
	music_player.stream = stream
	# 倍速练习：音高与速度一起变化，音频流位置也按该倍率推进
	music_player.pitch_scale = practice_rate
	_silent_clock = stream == null
	_song_finished = _silent_clock
	_audio_start_delay_remaining = 0.0
	_audio_clock = -INF
	_audio_stall = 0.0
	var lead_in: float = _first_note_time - LEAD_IN_SECONDS
	song_position_sec = _begin_audio(lead_in)
	# 子帧采样的时间基准：第一帧的鼠标事件铺在这之后
	_prev_mouse_time = song_position_sec
	# 时钟起点定好之后立刻锚定：第一帧的输入事件也要拿到正确的精确时间
	_anchor_clock()
	_update_lane_layout(false)
	mode = Mode.PLAYING
	score_display.set_chart_info(chart_info.get("metadata", {}))
	score_display.show_hud()
	ui.show_playing()
	# 自动播放不捕捉鼠标
	if sky_cursor != null:
		sky_cursor.set_process_input(not autoplay)
		sky_cursor.set_process_unhandled_input(not autoplay)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE if autoplay else Input.MOUSE_MODE_CAPTURED)


func is_autoplay() -> bool:
	return autoplay


## 按音频与延迟决定本局谱面时钟的起点，返回起始谱面时间。
## 非静默谱面在这里播放并定位音频；负延迟时先让谱面时钟追上再放音频。
func _begin_audio(lead_in: float) -> float:
	if _silent_clock:
		# 没有音频时不存在音频对齐问题，直接从首个物件前 3 秒开始
		return lead_in
	# 谱面时间与音频流位置使用同一套源时间
	var source_start := maxf(0.0, lead_in)
	music_player.play()
	music_player.seek(source_start)
	var chart_start := source_start - chart_latency_sec
	if chart_latency_sec < 0.0 and chart_start > lead_in:
		# 负延迟：音频应当晚于谱面开始。先让谱面时钟追上，期间暂停音频；
		# 倒计时按谱面时间（delta × practice_rate）递减。
		_audio_start_delay_remaining = chart_start - lead_in
		music_player.stream_paused = true
		return lead_in
	return chart_start


func is_paused() -> bool:
	return mode == Mode.PAUSED


func _pause_game() -> void:
	if mode != Mode.PLAYING:
		return
	mode = Mode.PAUSED
	music_player.stream_paused = true
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	ui.show_pause()
	get_tree().paused = true


func _on_resume_requested() -> void:
	if mode != Mode.PAUSED or ui.is_resume_counting_down():
		return
	ui.start_resume_countdown(PAUSE_COUNTDOWN_SECONDS)


func _on_resume_countdown_finished() -> void:
	if mode != Mode.PAUSED:
		return
	music_player.stream_paused = _audio_start_delay_remaining > 0.0
	_audio_clock = -INF
	_audio_stall = 0.0
	mode = Mode.PLAYING
	get_tree().paused = false
	# 暂停期间没有鼠标事件，恢复后从当前时刻重新开始铺子样本
	sky_cursor.clear_motion()
	_prev_mouse_time = song_position_sec
	_skip_swipe_frame = true
	_anchor_clock()
	ui.show_playing()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE if autoplay else Input.MOUSE_MODE_CAPTURED)


func _on_music_finished() -> void:
	_song_finished = true


func _finish_run() -> void:
	_audio_start_delay_remaining = 0.0
	music_player.stream_paused = false
	music_player.stop()
	mode = Mode.RESULT
	_clear_track_lights()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	# 对账自检：实际产生的判定数量必须等于打分用的总判定点，
	# 否则说明有判定点被漏掉。
	var judged_total := 0
	for key in counts:
		judged_total += int(counts[key])
	if judged_total != judge_point_count:
		print("[结算] 判定数量对不上：实际产生 %d 个，打分用的总判定点 %d 个（差 %d）" % [
			judged_total, judge_point_count, judged_total - judge_point_count])
	score_display.hide_hud()
	ui.show_result(int(round(score_value())), counts, chart_note_count, autoplay,
		judge_point_count, practice_rate)
	get_tree().paused = true


## 当前谱面的某一类数据：
## taps / holds / regions / forbiddens / slides / lane_changes / speed_groups / timing
func _chart_list(key: String) -> Array:
	var value: Variant = chart_info.get(key, [])
	if typeof(value) == TYPE_ARRAY:
		return value
	return []


## 清掉上一局的物件与飘字
func _clear_objects() -> void:
	_notes.clear()
	for node in get_children():
		if node is Label3D and node.has_method("show_judgement"):
			node.queue_free()
	_popup_pool.clear()


## 歌曲开始时刻
func song_start_time() -> float:
	return _first_note_time - LEAD_IN_SECONDS


## 歌曲结束时刻
func chart_end_time() -> float:
	return _last_note_time + 1.5


## 谱面侧的结束条件：最后物件的判定及收尾时间已经过去。
func _chart_has_ended() -> bool:
	return song_position_sec > chart_end_time()


## 歌曲侧的结束条件：音频自然播放完毕；没有音频时不存在需要等待的歌曲。
func _song_has_ended() -> bool:
	return _silent_clock or _song_finished


## 只有歌曲、谱面都结束，且全部物件完成判定后才允许结算。
func _should_finish_run() -> bool:
	return _chart_has_ended() and _song_has_ended() and not _notes.has_unjudged()


## 各物件在 _ready 里调用：登记自己的激活时刻。还没到就先 set_process(false)，
## 到点由 NoteScheduler 唤醒；激活之后物件一直跑到判定完成、自己登记销毁。
## 返回激活时刻（秒），仅供物件自己参考。
func schedule_activation(obj, head_sec: float, tail_sec: float, plane_y: float) -> float:
	var activation: float = VisibleWindow.activation_time(self, obj.speed_group,
		head_sec, tail_sec, plane_y)
	if song_position_sec < activation:
		_notes.enqueue_activation(activation, obj)
	return activation


## 物件判定完毕（不可能再产生判定）时登记销毁：立刻隐藏，下一帧开头真正释放。
func mark_for_destroy(obj) -> void:
	_notes.mark_for_destroy(obj)


## 运行时加载外部音频：mp3 直接喂字节流，ogg/wav 用各自的 load_from_file
func _load_audio(path: String) -> AudioStream:
	if path.is_empty():
		return null
	if path.begins_with("res://") or path.begins_with("user://"):
		# 项目内音频走资源加载
		return ResourceLoader.load(path) as AudioStream
	if not FileAccess.file_exists(path):
		return null
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return null
	match path.get_extension().to_lower():
		"mp3":
			var stream := AudioStreamMP3.new()
			stream.data = bytes
			return stream
		"ogg":
			return AudioStreamOggVorbis.load_from_file(path)
		"wav":
			return AudioStreamWAV.load_from_file(path)
	return null

func _process(delta):
	if mode != Mode.PLAYING:
		return
	# 每帧开头先销毁上一帧判定完成、登记待销毁的物件
	_notes.flush_destroyed()
	
	# 谱面时间 = 音频播放位置 − 系统音频延迟（换算成谱面时间）。
	# 谱面的 timing.offset_ms 已经在物件时间里，这里不再处理。
	# 倍速练习时谱面时钟按 practice_rate 推进；音频延后启动期间也按同一倍率
	# 推进谱面。音频结束后时钟继续按该倍率推进 ——
	# 否则谱面比音频长时时钟会卡住，永远跑不到谱面结尾、进不了结算。
	var waiting_for_audio := _audio_start_delay_remaining > 0.0
	if waiting_for_audio:
		_audio_start_delay_remaining = maxf(
			0.0, _audio_start_delay_remaining - delta * practice_rate)
		if _audio_start_delay_remaining <= 0.0:
			# 这一帧音频恢复播放：不能再按静默方式推进，否则谱面时钟会越过
			# 50ms 的跟随容差，音频跟随从此失效。
			waiting_for_audio = false
			music_player.stream_paused = false
			_audio_clock = -INF
			_audio_stall = 0.0
	var follow_audio := not _silent_clock and not waiting_for_audio
	if follow_audio:
		var playback: float = music_player.get_playback_position() - chart_latency_sec
		# 只在"音频确实在走、且没往回跳"时跟随它；否则视为音频已结束
		if music_player.playing and playback + 0.05 >= song_position_sec:
			if playback > _audio_clock + 1e-4:
				_audio_clock = playback
				_audio_stall = 0.0
			else:
				_audio_stall += delta
			# 音频长时间不动也改用自己的时钟，免得整局停住
			if _audio_stall > 0.5:
				follow_audio = false
			else:
				song_position_sec = playback
		else:
			follow_audio = false
	if _silent_clock or waiting_for_audio or not follow_audio:
		song_position_sec += delta * practice_rate
	# 时钟已定：锚定精确时间，本帧内派发的输入事件用它打时间戳
	_anchor_clock()
	_update_lane_layout(false)
	# 歌曲与谱面都结束才进结算。谱面先结束时，音频继续播放；音频先结束时，
	# 上面的静默推进逻辑让谱面时钟继续跑到结尾，因此两者先后顺序不影响条件。
	if _should_finish_run():
		_finish_run()
		return
	_pump_input()


## 每帧的输入侧工作：唤醒到点的物件 -> 维护按键时间线 -> 派发按键 / 鼠标 / 滑动
func _pump_input() -> void:
	_notes.run(song_position_sec)
	for history in track_keys:
		history.prune(song_position_sec)
	_dispatch_presses()
	# 本帧的鼠标事件一次取走，空域采样与滑键派发共用同一条路径
	var motion: PackedFloat64Array = sky_cursor.take_motion()
	var now: float = song_position_sec
	_deliver_mouse_sample(motion, _prev_mouse_time, now)
	_dispatch_swipe(motion, _prev_mouse_time, now)
	_prev_mouse_time = now


# ---------------------------------------------------------------- 速度与位置
func _build_speed_groups():
	speed_groups = {}
	for entry in _chart_list("speed_groups"):
		var gid: int = int(entry.get("id", 0))
		speed_groups[gid] = SpeedGroup.new(entry.get("segments", [[0.0, 1.0]]))
	if not speed_groups.has(0):
		speed_groups[0] = SpeedGroup.identity()
	default_speed_group = speed_groups[0]
	timing = TimingMap.new(_chart_list("timing"))


## 取速度组
func group_of(gid) -> SpeedGroup:
	if gid == null:
		return default_speed_group
	var key := int(gid)
	if speed_groups.has(key):
		return speed_groups[key]
	return default_speed_group


## 小节线：与编辑器演示视图一致，按默认速度映射绘制在 6K 平面上
func _build_bar_lines():
	bar_lines = BarLines.new()
	bar_lines.timing = timing
	bar_lines.span_ms = scroll_span_ms
	add_child(bar_lines)

## 当前时刻到 judge_time，该速度组滚过的毫秒数。
func scroll_ms(from_sec: float, to_sec: float, group: SpeedGroup = null) -> float:
	var g: SpeedGroup = group if group != null else default_speed_group
	if g == null or g.is_identity():
		return (to_sec - from_sec) * 1000.0   # 恒 1 倍速：距离就是时间差
	return g.scroll_ms(from_sec, to_sec)

## 滚动距离-> 世界 z：0 = 判定线，scroll_span_ms = 轨道远端。
func z_from_scroll_ms(distance_ms: float) -> float:
	return NOTE_SPAWN_Z * distance_ms / scroll_span_ms

## 判定时刻为 judge_time 的物件，此刻应处的 z。
func z_for_time(judge_time: float, group: SpeedGroup = null) -> float:
	return z_from_scroll_ms(scroll_ms(song_position_sec, judge_time, group))


## 持续型物件此刻的 z 范围：计算 [from_sec, to_sec] 的
## 两端以及区间内全部**折点**。
## 反向流速下中段的转折点可能比两端都更靠近或更远离判定线 —— 例如"先快速正向、
## 再快速反向"时，转折点可能是整条物件里唯一落在画面内的部分；只看两端会把这种
## 物件误判成不可见。z(t) 在折点之间是线性的，所以极值一定出现
## 在折点上。
func z_range_of_samples(from_sec: float, to_sec: float, group: SpeedGroup = null) -> Vector2:
	var lo := INF
	var hi := -INF
	var samples := PackedFloat64Array()
	samples.append(from_sec)
	if group != null:
		for cut in group.segment_starts_between(from_sec, to_sec):
			samples.append(cut)
	samples.append(to_sec)
	for t in samples:
		var z: float = z_for_time(t, group)
		lo = minf(lo, z)
		hi = maxf(hi, z)
	return Vector2(lo, hi)


# ---------------------------------------------------------------- 物件
## 物件一次建好、常驻场景，每帧只按"是否落在可见范围"决定显示 ——
## 这正是编辑器演示视图的做法。
## 反向流速下物件会从镜头一侧进入、甚至先后进出多次，用"提前 N 秒生成"
## 这种与位置无关的规则无法覆盖。
func _build_notes():
	# 判定点数从物件实例读取，确保计分分母与实际 tick 生成规则完全一致。
	judge_point_count = 0
	for entry in _chart_list("taps"):
		# 单轨: [时刻, 轨道] / [时刻, 轨道, 速度组]
		# 多轨: [时刻, 起始轨, 结束轨, 速度组]
		var note: Node3D
		if entry.size() >= 4:
			note = _spawner.spawn_note(entry[0], float(entry[1]), float(entry[2]),
				group_of(entry[3]))
		else:
			note = _spawner.spawn_note(entry[0], float(entry[1]), float(entry[1]),
				group_of(entry[2] if entry.size() > 2 else 0))
		_notes.register(note)
		judge_point_count += note.judgement_point_count()

	var holds := _chart_list("holds")
	var duration_orders := DrawOrder.build_hold_duration_orders(holds)
	for index in holds.size():
		var entry: Array = holds[index]
		# 单轨: [起始, 轨道, 时长] / [起始, 轨道, 时长, 速度组]
		# 多轨: [起始, 起始轨, 结束轨, 时长, 速度组]
		var hold: Node3D
		if entry.size() >= 5:
			hold = _spawner.spawn_hold(entry[0], float(entry[1]), float(entry[2]), entry[3],
				group_of(entry[4]), duration_orders[index])
		else:
			hold = _spawner.spawn_hold(entry[0], float(entry[1]), float(entry[1]), entry[2],
				group_of(entry[3] if entry.size() > 3 else 0), duration_orders[index])
		_notes.register(hold)
		judge_point_count += hold.judgement_point_count()

	for entry in _chart_list("regions"):
		var arc := _spawner.spawn_arc(entry,
			group_of(entry[3] if entry.size() > 3 else 0))
		_notes.register(arc)
		judge_point_count += arc.judgement_point_count()
	for entry in _chart_list("forbiddens"):
		var forbidden := _spawner.spawn_forbidden(entry,
			group_of(entry[3] if entry.size() > 3 else 0))
		_notes.register(forbidden)
		judge_point_count += forbidden.judgement_point_count()
	for entry in _chart_list("slides"):
		var slide := _spawner.spawn_slide(entry,
			group_of(entry[4] if entry.size() > 4 else 0))
		_notes.register(slide)
		judge_point_count += slide.judgement_point_count()
	judge_point_count = maxi(1, judge_point_count)

## 某个平面在画面上"还能看到"的最近 z：投影正好落到画面下边界的 z。
## 比它更靠近摄像机的部分一定在画面之外，可以裁掉。按 (平面高度, 窗口尺寸) 缓存；
## 摄像机随后撤量变化时由 _apply_track_visuals() 清空缓存。
func visible_z_near(plane_y: float = 0.0) -> float:
	var viewport := get_viewport()
	if viewport == null:
		return 8.0
	var size := viewport.get_visible_rect().size
	var key := Vector3(plane_y, size.x, size.y)
	if _z_near_cache.has(key):
		return float(_z_near_cache[key])
	var low := 0.0
	var high := maxf(1.0, camera.global_position.z - 0.2)
	for i in range(32):
		var mid := (low + high) * 0.5
		if camera.unproject_position(Vector3(0.0, plane_y, mid)).y <= size.y:
			low = mid
		else:
			high = mid
	_z_near_cache[key] = low
	return low


## 近端裁剪阈值：某个平面上"已经出了画面下边界"的 z，加上一点安全余量。
## 比它更靠近镜头的片元一定在画面之外：物件整段跳过不画，
## 分片的片元由 clip_behind_line 着色器直接丢弃 —— 即"超出摄像头近端范围的裁剪"。
func near_clip_z(plane_y: float = 0.0) -> float:
	return visible_z_near(plane_y) + NEAR_CLIP_SAFETY

## 物件这一段此刻是否落在可视范围内：
## 远端不超过轨道远端，近端不越过该平面在画面下边界的可视下界。
## 判定已经结束的物件由各自脚本负责消失，不在这里判断。
## plane_y = 物件所在的最高几何面。
func in_view(z_min: float, z_max: float, plane_y: float = 0.0) -> bool:
	return z_max >= NOTE_SPAWN_Z and z_min <= near_clip_z(plane_y)

## 所有物件共用的判定落地入口：更新统计、HUD 与飘字。
func apply_judgement(verdict: String, popup_position: Vector3 = Vector3.ZERO) -> void:
	if counts.has(verdict):
		counts[verdict] = int(counts[verdict]) + 1
	# 计分：只累加整数权重，
	# 分数由 score_value() 一次算出，避免逐次浮点累加的误差。
	score_units += int(SCORE_UNITS.get(verdict, 0))
	score_display.scores = int(round(score_value()))
	# --- 生成判定文本特效 ---
	show_judgement_popup(verdict, popup_position)



# 本帧收到、还没派发的键盘按下事件：[[精确时刻, 轨道], ...]
var _pending_presses: Array = []


## 用当前歌曲时刻重新锚定精确时钟
func _anchor_clock() -> void:
	var advance := song_position_sec - _clock_anchor_sec
	if _clock_anchor_valid and advance > 0.0:
		_clock_last_advance = clampf(advance, 0.001, CLOCK_EXTRAPOLATION_LIMIT)
	_clock_anchor_sec = song_position_sec
	_clock_anchor_usec = Time.get_ticks_usec()
	_clock_anchor_valid = true


## 帧内任意时刻的歌曲时刻 = 锚点 + 单调时钟外推。
## 输入事件在帧首派发，那一刻 song_position_sec 还是上一帧的值；用这个函数取
## "事件真正送达那一刻"的歌曲时间，使判定窗口大小与帧率解耦。
## 倍速练习时真实时间要乘 practice_rate 才换算成谱面时间。
## 外推量同时受两个上界约束：固定安全阀与
## "上一帧时钟实际推进量" —— 后者保证结果永远落在时钟坐标系里，不会越过下一帧。
func song_time_now() -> float:
	if not _clock_anchor_valid:
		return song_position_sec
	var elapsed := float(Time.get_ticks_usec() - _clock_anchor_usec) * 1e-6
	return _clock_anchor_sec + clampf(elapsed * practice_rate, 0.0, _clock_last_advance)


func _input(event):
	if mode != Mode.PLAYING:
		return
	if autoplay:
		return                       # 自动播放忽略一切输入
	# 鼠标移动由 SkyCursor 逐事件处理。这里只扫键盘动作，
	# 免得高回报率鼠标把动作表重扫一遍。
	if event is InputEventMouseMotion:
		return
	# 检查所有显示轨道的输入
	for display_index in TrackGeometry.DISPLAY_LANE_COUNT:
		var action: String = DISPLAY_ACTIONS[display_index]
		if event.is_action_pressed(action):
			# 长按判定需要完整的按下/松开时间线
			# 时间戳用"精确歌曲时间"：事件在帧首派发，直接用 song_position_sec 会偏早一帧
			var stamp := song_time_now()
			track_keys[display_index].record(stamp, true)
			# 临时轨道不存在时收到的按下只记录键盘状态，不参与判定
			if TrackGeometry.is_temp_index(display_index) \
					and not temp_lane_available_at(display_index, stamp):
				continue
			# 按下事件先攒起来，等 _process 里统一派发给物件
			_pending_presses.append([stamp, display_index])
			_set_track_light(display_index, true)   # 按键指示：点亮这条轨道
		elif event.is_action_released(action):
			# 抬起始终记录：淡出前按下的键要能正常清掉按住状态。
			track_keys[display_index].record(song_time_now(), false)
			_set_track_light(display_index, false)


## 某条轨道的按键时间线
func track_history(track: int) -> StateTimeline:
	return track_keys[track]


# --- 按键指示：节点收集与点亮由 TrackView 负责 ---
## 点亮 / 熄灭某条显示轨道的按键指示。
func _set_track_light(display_index: int, on: bool) -> void:
	_track_view.set_light(display_index, on)


## 全部熄灭
func _clear_track_lights() -> void:
	_track_view.clear_lights()


## 指定谱面时刻临时轨道是否可用：淡入、淡出过程中与完全出现时都可用。
## 输入事件按事件时刻判断，避免帧首派发时读到上一帧的存在度。
func temp_lane_available_at(display_index: int, seconds: float) -> bool:
	return TrackGeometry.is_temp_index(display_index) \
		and lane_presence_at(seconds) > TrackGeometry.TEMP_LANE_EPSILON


## 指定谱面时刻的临时轨道存在度：0 = 完全不存在，1 = 完全出现。
func lane_presence_at(seconds: float) -> float:
	if lane_changes == null:
		return 0.0
	return TrackGeometry.clamp_presence(lane_changes.presence_at(seconds))


## 按当前歌曲时刻更新临时轨道存在度；存在度变化时递增布局版本，
## 让已经生成的按键分片跟着中间四条轨道一起收拢 / 展开。
func _update_lane_layout(force: bool) -> void:
	var presence := lane_presence_at(song_position_sec)
	var changed := absf(presence - lane_presence) > 1e-6
	if not force and not changed:
		return
	lane_presence = presence
	if changed:
		lane_layout_revision += 1
	_apply_track_visuals()


## 按当前存在度重新摆放轨道面板、判定线与摄像头。
## 摄像头后撤时近端裁剪缓存随之作废。
func _apply_track_visuals() -> void:
	_sky_scale = TrackGeometry.board_width_scale(lane_presence)
	if _track_view.apply(lane_presence):
		_z_near_cache.clear()


## 天空合法区相对基础值的比例：临时轨道出现时与轨道总宽度同比放大。
func sky_scale() -> float:
	return _sky_scale


## 光标在当前天空合法区里的谱面横坐标。
## 输入层把合法区映射为 0..1，再线性换算到谱面范围；
## 临时轨道只改变世界坐标的映射，不改变这里的谱面坐标。
func sky_cursor_x() -> float:
	return sky_cursor.judge_chart_x()


## 给每个物件发一个错开的相位：
## 远处的物件隔帧算位置/可见性时，不会所有物件都挤在同一帧算。
var _view_phase_counter: int = 0

func view_phase() -> int:
	_view_phase_counter = (_view_phase_counter + 1) % VIEW_UPDATE_STRIDE
	return _view_phase_counter


## 本帧要不要重算这个物件的位置/可见性：
## 可见中 -> 每帧都算；不可见 -> 每 VIEW_UPDATE_STRIDE 帧算一次。
##
func view_due(shown: bool, phase: int) -> bool:
	if shown:
		return true
	return (Engine.get_process_frames() + phase) % VIEW_UPDATE_STRIDE == 0


# --- 鼠标采样：把本帧的事件路径还原成帧内多个子样本，交给空域 / 禁区 ---
## 鼠标事件在帧首被批量派发，物理上却发生在上一帧的时间里。
## 这里把本帧的每个事件按序号均匀铺到 [t0, t1] 上：
## 位置是真实的，时刻是按事件顺序估计的 —— Godot 的输入事件不带时间戳，
## 帧内采样能拿到的最细粒度也就是事件之间。
## 上一帧的时间基准：本帧事件铺在它到 song_position_sec 之间。
var _prev_mouse_time: float = 0.0
## 开局 / 恢复后的第一帧不派发滑动：捕获鼠标时指针会重新居中，
## 这一帧的位移可能包含一次与玩家操作无关的跳变。
var _skip_swipe_frame: bool = false


func _deliver_mouse_sample(motion: PackedFloat64Array, t0: float, t1: float) -> void:
	var count: int = motion.size() - 1
	if count <= 0:
		return
	# 先筛出本帧可采样的空域 / 禁区，避免对全部活动物件重复做类型判断
	var arcs: Array = []
	for node in _notes.live():
		if node is ArcNote and node.is_processing():
			arcs.append(node)
	if arcs.is_empty():
		return
	var start: float = minf(t0, t1)
	for node in arcs:
		# 基准点也采一次：本帧才激活的物件由此拿到第一个状态
		node.sample_mouse(start, float(motion[0]))
		for i in count:
			node.sample_mouse(lerpf(start, t1, float(i + 1) / float(count)),
				float(motion[i + 1]))


## 本帧的每一段横向移动 = 一次滑动；逐事件派发给所有"滑动区间与滑键区域相交"的滑键。
## 任意幅度都算，一次滑动可以同时命中多个滑键。
## 按事件派发可以保住帧内的方向反转：整帧净位移可能是 0。
func _dispatch_swipe(motion: PackedFloat64Array, t0: float, t1: float) -> void:
	if _skip_swipe_frame:
		_skip_swipe_frame = false
		return
	var count: int = motion.size() - 1
	if count <= 0:
		return
	var slides: Array = []
	for node in _notes.live():
		if node is SlideNote and not node.is_judged():
			slides.append(node)
	if slides.is_empty():
		return
	var start: float = minf(t0, t1)
	for i in count:
		var from_x: float = float(motion[i])
		var to_x: float = float(motion[i + 1])
		if absf(to_x - from_x) <= 1e-9:
			continue
		var low: float = minf(from_x, to_x)
		var high: float = maxf(from_x, to_x)
		var stamp: float = lerpf(start, t1, float(i + 1) / float(count))
		for node in slides:
			if node.is_judged():
				continue
			if node.region_intersects(low, high):
				node.on_swipe(from_x, to_x, stamp)


## 判定点（tick）时刻表 —— 与原版 `LogicalNotePlayer._pb` 的生成规则一致：
##  * 间隔 T = 半拍 = 60000/BPM × 0.5 毫秒；BPM ≥ 249.99 时先把 BPM 减半（T 翻倍）；
##  * 在 head + T、head + 2T、… ≤ tail 上各放一个 tick；
##  * 末尾再补一个落在 tail 的 tick，但它离最后一个网格点不足 2ms 时省略
##    （"不足半拍"的物件因此只剩末尾这一个点；时长 < 2ms 时连它都没有）；
##  * 地面长按另外还有"开头点击"那一个判定点，不在这里返回。
func judgement_ticks(head_sec: float, tail_sec: float) -> Array:
	var out: Array = []
	var duration := tail_sec - head_sec
	if duration <= 0.0:
		return out
	var bpm: float = 120.0 if timing == null else timing.bpm_at(head_sec)
	if bpm >= 249.99:
		bpm *= 0.5                     # 半拍过密：先把 BPM 减半
	var tick_sec: float = HOLD_INTERVAL_BEATS * 60.0 / maxf(1e-6, bpm)
	var offset := 0.0
	var guard := 0
	while duration + 1e-9 >= offset + tick_sec:
		offset += tick_sec
		out.append(head_sec + offset)
		guard += 1
		if guard > 100000:
			break
	if duration - offset >= 0.002 - 1e-9:
		out.append(head_sec + duration)
	return out


## 归一化横向余量（原版 0.02）换算到播放器的世界坐标。
## 合法区随轨道总宽度放大，余量按同一比例换算。
func sky_margin_world() -> float:
	return SKY_MARGIN_NORM * (TrackGeometry.SKY_MAX_X - TrackGeometry.SKY_MIN_X) \
		* _sky_scale


## 当前分数：由整数权重与各档数量一次算出
##  基础分 = 1e8 × (2·Exact+ + 2·Exact + 1·Near) / (2·判定点) + Exact+ 个数
##  最终分 = 基础分 × 倍速练习倍率^0.6
func score_value() -> float:
	var denominator := 2.0 * float(maxi(1, judge_point_count))
	var base := TOTAL_SCORE * float(score_units) / denominator \
		+ float(int(counts.get("Exact+", 0)))
	return base * pow(practice_rate, PRACTICE_SCORE_EXPONENT)


## 判定飘字：从池里取一个节点，没有就新建；动画结束后由回调收回。
func show_judgement_popup(judgement: String, popup_position: Vector3) -> void:
	var display_color := Color.WHITE
	var text := judgement
	# 自动播放：飘字统一显示 autoplay
	if autoplay:
		text = "autoplay"
	else:
		match judgement:
			"Exact+":
				display_color = Color.CYAN
			"Exact":
				display_color = Color.DARK_BLUE
			"Near":
				display_color = Color.LEMON_CHIFFON
	var popup = _take_popup()
	popup.position = popup_position
	popup.show_judgement(text, display_color)


## 取一个可复用的飘字节点；池空时新建并接上回收信号。
func _take_popup():
	while not _popup_pool.is_empty():
		var pooled = _popup_pool.pop_back()
		if is_instance_valid(pooled):
			return pooled
	var popup = JUDGEMENT_DISPLAY_SCENE.instantiate()
	add_child(popup)
	popup.finished.connect(_on_popup_finished)
	return popup


## 飘字动画结束：隐藏后收回池里，等下一次判定复用。
func _on_popup_finished(popup) -> void:
	if is_instance_valid(popup):
		popup.visible = false
		_popup_pool.append(popup)


## 单键命中判定。
## 把本帧收到的键盘按下事件派发给"范围内最近的、还没判定过、也还没接收过其它事件的
## 单键 / 长按开头"。一次按下只由一个物件消费；物件收到后由自己的判定器给档位。
## 派发窗口与原版一致：diff = 音符时间 − 按下时间 ∈ [−100ms, +150ms]
## （更早的按下不消费判定点，会留给后面的输入）。
func _dispatch_presses() -> void:
	if _pending_presses.is_empty():
		return
	for press in _pending_presses:
		var press_time: float = press[0]
		var track: int = press[1]
		var best = null
		var best_diff: float = INF
		for node in _notes.live():
			if not (node is Note) and not (node is HoldNote):
				continue
			# 已判定或已接收其它事件的物件跳过
			if node.is_judged() or not node.accepts_press():
				continue
			if not node.covers_lane(track):
				continue
			var diff: float = node.press_target_time() - press_time
			if not TapJudge.in_press_window(diff):
				continue
			diff = absf(diff)
			if diff < best_diff:
				best_diff = diff
				best = node
		if best != null:
			best.on_press(press_time, track)
	_pending_presses.clear()
