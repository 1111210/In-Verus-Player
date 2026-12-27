# game_main.gd
extends Node3D

## 会话编排：模式状态机、输入派发、物件生命周期与各子系统的协调。
## 计分、规则、音频时钟、菜单试听、轨道视觉与物件调度分别由独立模块负责。

@onready var music_player = $MusicPlayer
@onready var score_display = $ScoreOverlay
@onready var sky_cursor = $SkyCursor
@onready var ui: GameUI = $UI
@onready var camera: Camera3D = $Camera3D

const RUN_AUDIO_CLOCK_SCRIPT = preload("res://Scripts/run_audio_clock.gd")
var _clock = RUN_AUDIO_CLOCK_SCRIPT.new()
var _preview = null

# 歌曲时钟及音频状态由 RunAudioClock 独占，以下属性保留原有读写入口。
var song_position_sec: float:
	get:
		return _clock.position_sec
	set(value):
		_clock.position_sec = value
var chart_latency_sec: float:
	get:
		return _clock.chart_latency_sec
	set(value):
		_clock.chart_latency_sec = value
var _silent_clock: bool:
	get:
		return _clock.silent_clock
	set(value):
		_clock.silent_clock = value
var _song_finished: bool:
	get:
		return _clock.song_finished
	set(value):
		_clock.song_finished = value
var _song_end_chart_time: float:
	get:
		return _clock.song_end_chart_time
	set(value):
		_clock.song_end_chart_time = value
var _song_finished_at: float:
	get:
		return _clock.song_finished_at
	set(value):
		_clock.song_finished_at = value
var _song_finished_seen: bool:
	get:
		return _clock.song_finished_seen
	set(value):
		_clock.song_finished_seen = value
var _audio_start_delay_remaining: float:
	get:
		return _clock.audio_start_delay_remaining
	set(value):
		_clock.audio_start_delay_remaining = value
var _audio_clip_start_sec: float:
	get:
		return _clock.audio_clip_start_sec
	set(value):
		_clock.audio_clip_start_sec = value
var _audio_clip_end_sec: float:
	get:
		return _clock.audio_clip_end_sec
	set(value):
		_clock.audio_clip_end_sec = value
var _audio_trim_manual: bool:
	get:
		return _clock.audio_trim_manual
	set(value):
		_clock.audio_trim_manual = value
var _audio_clock: float:
	get:
		return _clock.audio_clock
	set(value):
		_clock.audio_clock = value
var _audio_stall: float:
	get:
		return _clock.audio_stall
	set(value):
		_clock.audio_stall = value
var _preview_active: bool:
	get:
		return _preview != null and _preview.is_active()
var _preview_player: AudioStreamPlayer:
	get:
		return _preview.player if _preview != null else null

const RUN_SCORE_SCRIPT = preload("res://Scripts/run_score.gd")
const RUN_RULES_SCRIPT = preload("res://Scripts/run_rules.gd")
const TIME_UNITS = preload("res://Scripts/time_units.gd")
const AUDIO_PREVIEW_SCRIPT = preload("res://Scripts/audio_preview.gd")
const AUDIO_LOADER_SCRIPT = preload("res://Scripts/audio_stream_loader.gd")
var _score = RUN_SCORE_SCRIPT.new()

# 计分状态由 RunScore 独占，以下属性保持旧调用方与自检的读写入口。
var counts: Dictionary:
	get:
		return _score.counts
	set(value):
		_score.counts = value
var score_units: int:
	get:
		return _score.score_units
	set(value):
		_score.score_units = value
var judge_point_count: int:
	get:
		return _score.judge_point_count
	set(value):
		_score.judge_point_count = value
var combo: int:
	get:
		return _score.combo
	set(value):
		_score.combo = value
var max_combo: int:
	get:
		return _score.max_combo
	set(value):
		_score.max_combo = value
# 判定窗口统一收敛到 TapJudge，见 Scripts/judges/tap_judge.gd
# 物件下落的起点 = 轨道最远端：物件在这里出现，不会再浮在轨道尽头之外
const NOTE_SPAWN_Z := TrackGeometry.TRACK_FAR_Z
# 预加载JudgementDisplay场景
const JUDGEMENT_DISPLAY_SCENE = preload("res://Scenes/judgement_display.tscn")
const TRACK_VIEW_SCRIPT = preload("res://Scripts/track_view.gd")
const NOTE_SCHEDULER_SCRIPT = preload("res://Scripts/note_scheduler.gd")
const SKY_DETACH_JUDGE_SCRIPT = preload("res://Scripts/judges/sky_detach_judge.gd")
const SETTINGS_STORE_SCRIPT = preload("res://Scripts/settings_store.gd")
const CHART_TEST_PROTOCOL_SCRIPT = preload("res://Scripts/chart_test_protocol.gd")
const SAVE_FAILED_HINT := "设置未能保存，本次修改只在本次运行中有效。"
# 点击开始后先等待三秒；谱面时钟从 -3 秒走到 0 秒，0 秒才进入谱面与音频起点
const LEAD_IN_SECONDS = 3.0
# 测试谱面从清单起点前 1 秒谱面时间直接开局；倍速下按谱面时钟缩放。
const TEST_LEAD_IN_SECONDS := 1.0
# 测试谱面的收尾余量沿用现有谱面尾部定义，不包含音频或结算等待。
const CHART_TAIL_SECONDS := 1.5
# 返回游戏前的固定倒计时
const PAUSE_COUNTDOWN_SECONDS := 3.0
# 歌曲与谱面都结束后，结算界面前再等待的谱面秒数
const RESULT_WAIT_SECONDS := 3.0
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
enum Mode { MENU, PLAYING, PAUSED, RESULT, EXITING }
var mode: int = Mode.MENU
# 测试会话由启动清单提供起点与倍速，本局完成后直接退出。
var _chart_test_active: bool = false
var _chart_test_start_sec: float = 0.0
var _chart_test_rate: float = 1.0
var _chart_test_chart: Dictionary = {}
var _chart_test_stream: AudioStream = null
var _chart_test_exiting: bool = false
# 音频延迟：正数让谱面落后音频，负数让音频落后谱面。
# 这里表示系统播放通道的真实时间延迟，设置值不随倍速变化；
# 换算成谱面时间时按 practice_rate 放大。
var chart_delay_ms: float = 0.0
# 基本流速倍率：1.0 = 默认速度；数值越大，物件从轨道尽头到判定线的时间越短
var speed_multiplier: float = 1.0
# 倍速练习倍率：音频与谱面时钟按该倍率推进，物件在屏幕上的移动速度保持不变
var practice_rate: float = 1.0
# 主界面练习模式的开关与所选时间范围（原谱面/音频时间轴，秒）
var practice_mode: bool = false
var practice_start_sec: float = 0.0
var practice_end_sec: float = 0.0
# 鼠标灵敏度：任意正浮点数，1.0 = 默认手感
var mouse_sensitivity: float = 1.0
# 当前这一局使用的谱面
var chart_info: Dictionary = {}
var _pending_chart: Dictionary = {}
# 开始界面当前选中的谱面路径；文件能否解析在点击开始游戏时重新确认
var _pending_chart_path: String = ""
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
# 自动播放：忽略输入、不捕捉鼠标，所有判定点自动 Exact+
var autoplay: bool = false
var _first_note_time: float = 0.0
# 当前一局启用练习范围时，有效片段在原谱面时间轴上的起止时刻
var _practice_active: bool = false
var _practice_range_start_sec: float = 0.0
var _practice_range_end_sec: float = 0.0
# 当前一局谱面时钟起点与谱面结束时刻（均在原谱面时间轴上）
var _run_start_sec: float = -LEAD_IN_SECONDS
var _run_chart_end_sec: float = 0.0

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
var scroll_span_ms: float = RUN_RULES_SCRIPT.DEFAULT_SCROLL_SPAN_MS
var _z_near_cache: Dictionary = {}
var _spawner: ChartObjectSpawner = null
# 物件激活队列、待销毁队列与活动物件表
var _notes = null
# 开始界面设置、谱面路径的读取与保存；持久化音频延迟、基本流速、灵敏度与谱面路径
var _settings_store = null
var _settings: Dictionary = {}
# 空域、禁区各自的类别级脱离时长与 tick 结算状态
var _sky_detach = SKY_DETACH_JUDGE_SCRIPT.new()
var _forbidden_detach = SKY_DETACH_JUDGE_SCRIPT.new()

func _ready():
	var launch: Dictionary = CHART_TEST_PROTOCOL_SCRIPT.parse_launch_args(
		OS.get_cmdline_user_args())
	if bool(launch.get("requested", false)):
		if not bool(launch.get("ok", false)):
			_report_chart_test_startup_failure(
				str(launch.get("error_code", "INVALID_LAUNCH_ARGUMENTS")),
				str(launch.get("message", "测试启动参数无效")))
			return
		var prepared := _prepare_chart_test_resources(launch["config"])
		if not bool(prepared.get("ok", false)):
			_report_chart_test_startup_failure(
				str(prepared["error_code"]), str(prepared["message"]))
			return
		_chart_test_active = true
		_apply_chart_test_config(launch["config"], prepared)
		# 尚未绘制任何一帧前先隐藏主菜单；整个测试会话都不显示开始界面。
		ui.visible = false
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
	ui.practice_mode_changed.connect(_on_practice_mode_changed)
	ui.practice_range_changed.connect(_on_practice_range_changed)
	ui.preview_requested.connect(_on_preview_requested)
	ui.retry_pressed.connect(_on_retry_pressed)
	ui.menu_pressed.connect(_on_menu_pressed)
	ui.test_exit_requested.connect(_on_test_exit_requested)
	ui.pause_requested.connect(_pause_game)
	ui.resume_requested.connect(_on_resume_requested)
	ui.resume_countdown_finished.connect(_on_resume_countdown_finished)
	_settings_store = SETTINGS_STORE_SCRIPT.new()
	var saved_settings: Dictionary = _settings_store.load_values()
	var load_error: String = _settings_store.last_error
	_settings = _settings_store.normalize(saved_settings)
	_apply_settings(_settings)
	ui.apply_settings(_settings)
	ui.set_hint(load_error)
	if not load_error.is_empty():
		push_warning("[设置] " + load_error)
	music_player.stop()
	_clock.bind_player(music_player)
	_setup_preview_player()
	ui.set_chart_test_mode(_chart_test_active)
	if _chart_test_active:
		if not _enter_chart_test_session():
			_report_chart_test_startup_failure("SESSION_INIT_FAILED",
				"无法建立测试会话")
			return
		print(CHART_TEST_PROTOCOL_SCRIPT.READY_LINE)
	else:
		ui.settings_changed.connect(_on_settings_changed)
		ui.show_menu()
		_restore_last_chart(str(_settings["last_chart_path"]))
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		mode = Mode.MENU
		get_tree().paused = true          # 菜单阶段冻结 3D 世界


## 读取测试清单所指的谱面与音频；失败在启动任何会话前转换为握手错误。
func _prepare_chart_test_resources(config: Dictionary) -> Dictionary:
	var loader := ChartLoader.new()
	loader.set_sky_range(TrackGeometry.SKY_MIN_X, TrackGeometry.SKY_MAX_X)
	var loaded := loader.load_file(str(config["chart_path"]))
	if loaded.is_empty():
		return {
			"ok": false,
			"error_code": "CHART_LOAD_FAILED",
			"message": "谱面加载失败：%s" % loader.last_error,
		}
	var metadata: Variant = loaded.get("metadata", {})
	var declared_audio := ""
	if typeof(metadata) == TYPE_DICTIONARY:
		declared_audio = str(metadata.get("audio_file", "")).strip_edges()
	var stream: AudioStream = null
	if not declared_audio.is_empty():
		var resolved := str(loaded.get("audio_path", ""))
		if resolved.is_empty():
			return {
				"ok": false,
				"error_code": "AUDIO_LOAD_FAILED",
				"message": "找不到谱面声明的音频：%s" % declared_audio,
			}
		stream = _load_audio(resolved)
		var length := 0.0 if stream == null else stream.get_length()
		if stream == null or not is_finite(length) or length <= 1e-6:
			return {
				"ok": false,
				"error_code": "AUDIO_LOAD_FAILED",
				"message": "无法加载谱面声明的音频：%s" % resolved,
			}
	return {"ok": true, "chart": loaded, "stream": stream}


func _apply_chart_test_config(config: Dictionary, prepared: Dictionary) -> void:
	_chart_test_start_sec = float(config["start_sec"])
	_chart_test_rate = float(config["rate"])
	_chart_test_chart = prepared["chart"]
	_chart_test_stream = prepared["stream"]


## 在完整完成设置与界面搭建后直接开局；就绪握手由调用成功后的启动路径输出。
func _enter_chart_test_session() -> bool:
	_finish_preview_playback()
	_chart_test_exiting = false
	ui.set_chart_test_mode(true)
	ui.visible = true
	ui.show_playing()
	get_tree().paused = false
	_start_run()
	return mode == Mode.PLAYING


func _report_chart_test_startup_failure(error_code: String, detail: String) -> void:
	if is_instance_valid(ui):
		ui.visible = false
	printerr(CHART_TEST_PROTOCOL_SCRIPT.format_error_line(error_code, detail))
	mode = Mode.EXITING
	get_tree().quit(1)

# ---------------------------------------------------------------- 开始 / 结算
## 把规范化后的设置写入当前会话字段。
func _apply_settings(settings: Dictionary) -> void:
	chart_delay_ms = float(settings["chart_delay_ms"])
	speed_multiplier = float(settings["speed_multiplier"])
	mouse_sensitivity = float(settings["mouse_sensitivity"])


## 启动时恢复上次谱面路径：只检查文件是否存在，不读取或解析文件内容。
func _restore_last_chart(path: String) -> void:
	_pending_chart = {}
	_pending_chart_path = ""
	if path.is_empty():
		return
	if FileAccess.file_exists(path):
		_pending_chart_path = path
		ui.set_chart_info("已恢复上次选择的谱面：%s" % path, true)
		return
	_settings["last_chart_path"] = ""
	ui.set_chart_info("上次选择的谱面不存在：%s" % path, false)
	ui.set_hint("上次选择的谱面不存在，请重新选择：%s" % path)
	if not _settings_store.save_values(_settings):
		push_warning("[设置] " + _settings_store.last_error)


## 记录选中的谱面路径并保存全部设置；返回是否成功写入。
func _remember_last_chart(path: String) -> bool:
	_settings["last_chart_path"] = path
	if _settings_store.save_values(_settings):
		return true
	push_warning("[设置] " + _settings_store.last_error)
	return false


## 开始界面的有效设置变化时更新会话字段并立即保存；失败只在菜单提示，不打断操作。
func _on_settings_changed(settings: Dictionary) -> void:
	var merged: Dictionary = _settings.duplicate(true)
	merged.merge(settings, true)
	var normalized: Dictionary = _settings_store.normalize(merged)
	_settings = normalized
	_apply_settings(normalized)
	if _settings_store.save_values(normalized):
		return
	push_warning("[设置] " + _settings_store.last_error)
	ui.set_hint(SAVE_FAILED_HINT)


## 选择谱面：只做解析与展示，真正开始要按"开始游戏"
func _on_chart_selected(path: String) -> void:
	_finish_preview_playback()
	ui.set_hint("")
	var loader := ChartLoader.new()
	loader.set_sky_range(TrackGeometry.SKY_MIN_X, TrackGeometry.SKY_MAX_X)
	var loaded := loader.load_file(path)
	if loaded.is_empty():
		_pending_chart = {}
		_pending_chart_path = ""
		ui.set_chart_info("加载失败：%s" % loader.last_error, false)
		ui.set_hint("谱面加载失败：%s" % loader.last_error)
		return
	_pending_chart = loaded
	_pending_chart_path = path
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
	ui.configure_practice_range(_practice_duration_for(loaded))
	var remembered := _remember_last_chart(path)
	if not loader.last_error.is_empty():
		ui.set_hint("提示：" + loader.last_error)
	elif not remembered:
		ui.set_hint(SAVE_FAILED_HINT)


## 练习模式开关变化：关闭时停止试听；打开且只恢复了路径时先解析谱面，
## 这样单选框、范围滑条与试听按钮的可用状态始终对应一份合法谱面。
func _on_practice_mode_changed(enabled: bool) -> void:
	_finish_preview_playback()
	if not enabled:
		return
	if _pending_chart.is_empty() and not _pending_chart_path.is_empty():
		_on_chart_selected(_pending_chart_path)
	elif not _pending_chart.is_empty() and not ui.practice_range_ready():
		ui.configure_practice_range(_practice_duration_for(_pending_chart))


func _on_practice_range_changed(_start_sec: float, _end_sec: float) -> void:
	_finish_preview_playback()


func _on_start_pressed(new_chart_delay_ms: float, speed: float,
		new_practice_rate: float, new_mouse_sensitivity: float = 1.0) -> void:
	_finish_preview_playback()
	var normalized: Dictionary = SETTINGS_STORE_SCRIPT.normalize({
		"chart_delay_ms": new_chart_delay_ms,
		"speed_multiplier": speed,
	})
	chart_delay_ms = float(normalized["chart_delay_ms"])
	speed_multiplier = float(normalized["speed_multiplier"])
	practice_rate = clampf(new_practice_rate,
		SETTINGS_STORE_SCRIPT.PRACTICE_RATE_MIN, SETTINGS_STORE_SCRIPT.PRACTICE_RATE_MAX)
	# 输入框已经校验过；这里再防一次，非法值保留上一局的设置
	if is_finite(new_mouse_sensitivity) and new_mouse_sensitivity > 0.0:
		mouse_sensitivity = new_mouse_sensitivity
	if _pending_chart_path.is_empty():
		ui.set_hint("还没有选择谱面。")
		return
	# 每次从开始界面进入游戏都按当前文件重新解析，恢复的路径与后续文件变化都在这里确认。
	var loader := ChartLoader.new()
	loader.set_sky_range(TrackGeometry.SKY_MIN_X, TrackGeometry.SKY_MAX_X)
	var loaded := loader.load_file(_pending_chart_path)
	if loaded.is_empty():
		_pending_chart = {}
		ui.set_chart_info("加载失败：%s" % loader.last_error, false)
		ui.set_hint("谱面加载失败：%s" % loader.last_error)
		return
	_pending_chart = loaded
	var chart_duration := _practice_duration_for(loaded)
	ui.configure_practice_range(chart_duration, not ui.practice_range_ready())
	var selected := ui.practice_range()
	practice_mode = ui.practice_mode_enabled()
	practice_start_sec = selected.x
	practice_end_sec = selected.y
	chart_info = _pending_chart
	_start_run()


func _on_retry_pressed() -> void:
	_start_run()


func _on_menu_pressed() -> void:
	if _chart_test_active:
		_exit_chart_test()
		return
	mode = Mode.MENU
	_finish_preview_playback()
	_clock.stop()
	lane_changes = null
	_update_lane_layout(true)
	ui.show_menu()
	score_display.hide_hud()
	_clear_track_lights()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	get_tree().paused = true


## 开始一局：应用设置 -> 重建物件 -> 普通模式从起点前 3 秒、测试模式从前 1 秒开始预备
func _start_run() -> void:
	_finish_preview_playback()
	if _chart_test_active:
		# 测试每局都从启动清单与原始内存快照重建，重试不沿用上一局的筛选结果。
		chart_info = _chart_test_chart
		autoplay = false
		practice_mode = true
		practice_start_sec = _chart_test_start_sec
		practice_rate = _chart_test_rate
		_chart_test_exiting = false
	if chart_info.is_empty():
		if _chart_test_active:
			return
		# 没有谱面就没得打：留在菜单，提示先去选一份 JSON
		ui.set_hint("还没有谱面。")
		ui.show_menu()
		get_tree().paused = true
		return
	get_tree().paused = false
	autoplay = false if _chart_test_active else ui.autoplay_enabled()
	practice_rate = clampf(practice_rate,
		SETTINGS_STORE_SCRIPT.PRACTICE_RATE_MIN, SETTINGS_STORE_SCRIPT.PRACTICE_RATE_MAX)
	speed_multiplier = clampf(speed_multiplier,
		SETTINGS_STORE_SCRIPT.SPEED_MIN, SETTINGS_STORE_SCRIPT.SPEED_MAX)
	_clear_objects()
	# 上一局的按键跳变必须清掉：新一局的时钟会退回到开头，StateTimeline.record() 会把
	# 更早的时间戳当成"时间倒流"整条丢弃，而长按判定仍然会查到上一局的按键
	# —— 表现就是"重开一局后完全不按也能拿 Exact+"。
	for history in track_keys:
		history.clear()
	_sky_detach.reset()
	_forbidden_detach.reset()
	# 输入端状态复位：上一局的待派发按键不能带进新的一局
	_pending_presses.clear()
	# 鼠标事件路径同样复位：新一局不继承上一局的位置与灵敏度
	sky_cursor.sensitivity = mouse_sensitivity
	sky_cursor.snap_actual_to_judge()
	sky_cursor.clear_motion()
	_skip_swipe_frame = true
	_clear_track_lights()
	scroll_span_ms = RUN_RULES_SCRIPT.DEFAULT_SCROLL_SPAN_MS * practice_rate \
		/ maxf(SETTINGS_STORE_SCRIPT.SPEED_MIN, speed_multiplier)
	# 谱面 timing.offset_ms 已经算进物件时间，它是音频流内的偏移：
	# 倍速播放时源时间不变，真实耗时按 1/rate 变化，不能再乘倍速。
	# 系统播放通道延迟是真实时间，设置值不变，换算成谱面时间时按倍速放大。
	chart_latency_sec = chart_delay_ms / 1000.0 * practice_rate
	_build_speed_groups()
	# 练习模式沿用原谱面时间轴：只保留开始时刻落在所选范围内的物件。
	# 测试会话没有由音频或开始界面产生的高边界，所有开始时刻不早于测试起点的物件入选。
	_practice_active = practice_mode
	var range_start := 0.0
	var range_end := 0.0
	var test_has_objects := false
	if _practice_active:
		range_start = maxf(0.0, practice_start_sec) if is_finite(practice_start_sec) else 0.0
		if _chart_test_active:
			chart_info = RUN_RULES_SCRIPT.filter_chart_for_practice(chart_info, range_start, INF)
			test_has_objects = int(chart_info.get("note_count", 0)) > 0
		else:
			range_end = maxf(range_start, practice_end_sec) if is_finite(practice_end_sec) else range_start
			chart_info = RUN_RULES_SCRIPT.filter_chart_for_practice(chart_info, range_start, range_end)
	_practice_range_start_sec = range_start
	# ChartLoader 已经算好谱面边界；物件的活跃窗口直接使用这份结果。
	_first_note_time = maxf(0.0, float(chart_info.get("first_time", 0.0)))
	_last_note_time = maxf(float(chart_info.get("last_time", 0.0)), 0.0)
	if _chart_test_active:
		# 测试谱面的终点只由保留物件决定：收尾余量不是结算等待，也不取音频长度。
		range_end = range_start if not test_has_objects else _last_note_time + CHART_TAIL_SECONDS
		_run_start_sec = range_start - TEST_LEAD_IN_SECONDS
		_run_chart_end_sec = range_end
	else:
		_run_start_sec = range_start - LEAD_IN_SECONDS
		_run_chart_end_sec = maxf(range_end, _last_note_time + CHART_TAIL_SECONDS) \
			if _practice_active else _last_note_time + CHART_TAIL_SECONDS
	_practice_range_end_sec = range_end
	# 普通开局固定从起点前 3 秒预备，测试会话从起点前 1 秒预备；
	# 负时刻的 BPM、流速与轨道数变化都在这段谱面时间里处理。
	song_position_sec = _run_start_sec
	lane_changes = LaneChangeTimeline.new(_chart_list("lane_changes"))
	_update_lane_layout(true)
	_build_notes()
	if bar_lines != null:
		bar_lines.timing = timing
		bar_lines.span_ms = scroll_span_ms
	_score.reset(judge_point_count, autoplay)
	score_display.reset()
	# 自动播放：连击数与最大连击固定为本局判定点总数
	if autoplay:
		score_display.set_combo(combo)
	# 音频：按谱面记录的音频文件加载；谱面没带音频就用静默时钟
	var stream := _chart_test_stream if _chart_test_active \
		else _load_audio(str(chart_info.get("audio_path", "")))
	var stream_length := 0.0 if stream == null else maxf(0.0, stream.get_length())
	# 测试模式不按谱面收尾截断音频流，是否提前退出只由谱面时钟决定。
	var active_audio_end := range_end if _practice_active and not _chart_test_active \
		else stream_length
	_clock.start_run(music_player, stream, _run_start_sec, practice_rate,
		chart_latency_sec, range_start if _practice_active else 0.0,
		active_audio_end, not _chart_test_active)
	# 子帧采样的时间基准：第一帧的鼠标事件铺在这之后
	_prev_mouse_time = song_position_sec
	_sky_detach.begin(song_position_sec, sky_cursor.judge_chart_x(), autoplay)
	_forbidden_detach.begin(song_position_sec, sky_cursor.judge_chart_x(), autoplay)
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


func is_paused() -> bool:
	return mode == Mode.PAUSED


func _pause_game() -> void:
	if mode != Mode.PLAYING:
		return
	mode = Mode.PAUSED
	_clock.pause_audio()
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
	_clock.resume_after_pause()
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
	_clock.notify_player_finished()


func _finish_run() -> void:
	if _chart_test_active:
		_exit_chart_test()
		return
	_clock.stop()
	mode = Mode.RESULT
	_clear_track_lights()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	# 对账自检：实际产生的判定数量必须等于打分用的总判定点，
	# 否则说明有判定点被漏掉。
	var judged_total := 0
	for key in counts:
		judged_total += int(counts[key])
	# 练习范围可能合法地不包含任何物件，空局没有实际判定点可对账。
	if chart_note_count > 0 and judged_total != judge_point_count:
		print("[结算] 判定数量对不上：实际产生 %d 个，打分用的总判定点 %d 个（差 %d）" % [
			judged_total, judge_point_count, judged_total - judge_point_count])
	score_display.hide_hud()
	ui.show_result(int(round(score_value())), counts, total_accuracy_value(), autoplay,
		judge_point_count, practice_rate, max_combo)
	get_tree().paused = true


## 测试谱面完成只由谱面时钟越过测试结束时刻决定；音频进度不参与判据。
func _chart_test_has_ended() -> bool:
	return _chart_test_active \
		and song_position_sec >= _run_chart_end_sec - TIME_UNITS.EPS_SEC


func _on_test_exit_requested() -> void:
	if _chart_test_active:
		_exit_chart_test()


## 测试结束与从暂停退出走同一个无结算出口，正常退出码为零。
func _exit_chart_test() -> void:
	if not _chart_test_active or _chart_test_exiting:
		return
	_chart_test_exiting = true
	mode = Mode.EXITING
	_clock.stop()
	_finish_preview_playback()
	if is_instance_valid(ui):
		ui.visible = false
	if score_display != null:
		score_display.hide_hud()
	_clear_track_lights()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	get_tree().quit(0)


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
	return _run_start_sec


## 歌曲结束时刻
func chart_end_time() -> float:
	return _run_chart_end_sec


## 谱面侧的结束条件：最后物件的判定及收尾时间已经过去。
func _chart_has_ended() -> bool:
	return song_position_sec > chart_end_time()


## 歌曲侧的结束条件：音频自然播放完毕，且谱面时钟已经走到音频流末端。
## 谱面时钟 = 播放位置 − 音频延迟，因此正延迟下 finished 信号会先到，
## 需要等谱面时间走到流长度；无音频时不存在需要等待的歌曲。
func _song_has_ended() -> bool:
	if _silent_clock:
		return true
	return _song_finished \
		and song_position_sec >= _song_end_chart_time - TIME_UNITS.EPS_SEC


## 结算等待的起点：谱面结束、音频流末端与音频结束信号三者中最晚的时刻。
func _settlement_ready_time() -> float:
	var ready_time := chart_end_time()
	if not _silent_clock:
		ready_time = maxf(ready_time, _song_end_chart_time)
		if is_finite(_song_finished_at):
			ready_time = maxf(ready_time, _song_finished_at)
	return ready_time + RESULT_WAIT_SECONDS


## 歌曲与谱面都结束、三秒等待已满，且全部物件完成判定后才允许结算。
func _should_finish_run() -> bool:
	return _chart_has_ended() and _song_has_ended() \
		and song_position_sec >= _settlement_ready_time() - TIME_UNITS.EPS_SEC \
		and not _notes.has_unjudged()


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
	return AUDIO_LOADER_SCRIPT.load_stream(path)


## 练习范围时间轴的总长度：取谱面尾部与可加载音频长度中的较大值。
## 试听与练习滑条共用这个上限，音频不存在时仍可按谱面时间选择。
func _practice_duration_for(chart: Dictionary) -> float:
	var duration := maxf(0.0, float(chart.get("last_time", 0.0)))
	var path_value: Variant = chart.get("audio_path", "")
	if typeof(path_value) == TYPE_STRING:
		var stream := _load_audio(str(path_value))
		if stream != null:
			var stream_length := stream.get_length()
			if is_finite(stream_length) and stream_length > 0.0:
				duration = maxf(duration, stream_length)
	return duration if is_finite(duration) else 0.0


## 按物件开始时刻筛选练习范围：五类物件统一比较各自数组的第 0 项，
## 边界闭区间；持续型物件只要开始时刻入选就整段保留。其他时间映射字段沿用原谱面。
static func filter_chart_for_practice(chart: Dictionary, start_sec: float,
		end_sec: float) -> Dictionary:
	return RUN_RULES_SCRIPT.filter_chart_for_practice(chart, start_sec, end_sec)


func _setup_preview_player() -> void:
	_preview = AUDIO_PREVIEW_SCRIPT.new()
	_preview.name = "AudioPreview"
	add_child(_preview)
	_preview.active_changed.connect(_on_preview_active_changed)


## 试听选中的源音频片段。路径字段缺失、文件不存在或流无效时直接返回，
## 不改变试听按钮、提示文字或当前播放状态；正在试听时再次点击则停止。
func _on_preview_requested(start_sec: float, end_sec: float) -> void:
	if mode != Mode.MENU:
		return
	if not is_finite(start_sec) or not is_finite(end_sec):
		return
	if not ui.practice_mode_enabled() or _pending_chart.is_empty():
		return
	var path_value: Variant = _pending_chart.get("audio_path", "")
	if typeof(path_value) != TYPE_STRING:
		return
	var path := str(path_value)
	if path.is_empty():
		return
	_preview.toggle(path, start_sec, end_sec)


func _on_preview_active_changed(active: bool) -> void:
	if ui != null:
		ui.set_preview_playing(active)


## 停止试听并复位按钮；只在实际有试听会话时改界面状态。
func _finish_preview_playback() -> void:
	if _preview != null:
		_preview.stop()


func _process(delta):
	if mode != Mode.PLAYING:
		return
	# 每帧开头先销毁上一帧判定完成、登记待销毁的物件
	_notes.flush_destroyed()
	
	# 时钟与音频跟随由 RunAudioClock 统一推进并重新锚定帧内精确时间。
	_clock.advance(delta)
	_update_lane_layout(false)
	# 测试会话只看谱面时钟是否越过测试谱面结束时刻，到点立即无结算退出。
	if _chart_test_has_ended():
		_exit_chart_test()
		return
	# 普通会话需歌曲与谱面都结束并再等待三秒才进结算。谱面先结束时，音频继续播放；
	# 音频先结束时，上面的静默推进逻辑让谱面时钟继续走到结尾。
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
	chart_note_count = 0
	for entry in _chart_list("taps"):
		if float(entry[0]) < -TIME_UNITS.EPS_SEC:
			continue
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
		chart_note_count += 1
		judge_point_count += note.judgement_point_count()

	# 开始时刻为负数的物件不生成，也不计入物件数与判定点数。
	var holds: Array = []
	for entry in _chart_list("holds"):
		if float(entry[0]) >= -TIME_UNITS.EPS_SEC:
			holds.append(entry)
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
		chart_note_count += 1
		judge_point_count += hold.judgement_point_count()

	for entry in _chart_list("regions"):
		if float(entry[0]) < -TIME_UNITS.EPS_SEC:
			continue
		var arc := _spawner.spawn_arc(entry,
			group_of(entry[3] if entry.size() > 3 else 0))
		_notes.register(arc)
		_sky_detach.register(arc.judge)
		chart_note_count += 1
		judge_point_count += arc.judgement_point_count()
	for entry in _chart_list("forbiddens"):
		if float(entry[0]) < -TIME_UNITS.EPS_SEC:
			continue
		var forbidden := _spawner.spawn_forbidden(entry,
			group_of(entry[3] if entry.size() > 3 else 0))
		_notes.register(forbidden)
		_forbidden_detach.register(forbidden.judge)
		chart_note_count += 1
		judge_point_count += forbidden.judgement_point_count()
	for entry in _chart_list("slides"):
		if float(entry[0]) < -TIME_UNITS.EPS_SEC:
			continue
		var slide := _spawner.spawn_slide(entry,
			group_of(entry[4] if entry.size() > 4 else 0))
		_notes.register(slide)
		chart_note_count += 1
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
	if _score.record(verdict, autoplay):
		score_display.set_combo(combo)
		score_display.set_accuracy(accuracy_value())
	score_display.scores = int(round(score_value()))
	# --- 生成判定文本特效 ---
	show_judgement_popup(verdict, popup_position)



# 本帧收到、还没派发的键盘按下事件：[[精确时刻, 轨道], ...]
var _pending_presses: Array = []


## 用当前歌曲时刻重新锚定精确时钟
func _anchor_clock() -> void:
	_clock.anchor_now()


## 帧内任意时刻的歌曲时刻 = 锚点 + 单调时钟外推。
## 输入事件在帧首派发，那一刻 song_position_sec 还是上一帧的值；用这个函数取
## "事件真正送达那一刻"的歌曲时间，使判定窗口大小与帧率解耦。
## 倍速练习时真实时间要乘 practice_rate 才换算成谱面时间。
## 外推量同时受两个上界约束：固定安全阀与
## "上一帧时钟实际推进量" —— 后者保证结果永远落在时钟坐标系里，不会越过下一帧。
func song_time_now() -> float:
	return _clock.now_sec()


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


## 空域或禁区的类别脱离进度 0..1，供物件按脱离时长做配色。
## forbidden 为 true 时取禁区的独立计时，否则取空域的计时。
func sky_detach_ratio(forbidden: bool) -> float:
	if forbidden:
		return _forbidden_detach.detach_ratio()
	return _sky_detach.detach_ratio()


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


# --- 鼠标采样：把本帧的事件路径还原成帧内多个子样本，交给空域 / 禁区的类别判定 ---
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
	# 没有鼠标移动也要推进脱离时长：空域离开后时间仍在走。
	if count <= 0:
		_sky_detach.advance_to(t1)
		_forbidden_detach.advance_to(t1)
		return
	var start: float = minf(t0, t1)
	# motion[0] 是第一个事件之前的基准位置；先按它推进到本段起点。
	_sky_detach.set_cursor_x(float(motion[0]))
	_forbidden_detach.set_cursor_x(float(motion[0]))
	_sky_detach.advance_to(start)
	_forbidden_detach.advance_to(start)
	for i in count:
		var stamp: float = lerpf(start, t1, float(i + 1) / float(count))
		# 先用旧光标位置推进到事件时刻，再在事件时刻应用新位置。
		_sky_detach.advance_to(stamp)
		_forbidden_detach.advance_to(stamp)
		var cursor_x: float = float(motion[i + 1])
		_sky_detach.set_cursor_x(cursor_x)
		_forbidden_detach.set_cursor_x(cursor_x)
	_sky_detach.advance_to(t1)
	_forbidden_detach.advance_to(t1)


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
		if absf(to_x - from_x) <= TIME_UNITS.EPS_SEC:
			continue
		var low: float = minf(from_x, to_x)
		var high: float = maxf(from_x, to_x)
		var stamp: float = lerpf(start, t1, float(i + 1) / float(count))
		for node in slides:
			if node.is_judged():
				continue
			if node.region_intersects(low, high):
				node.on_swipe(from_x, to_x, stamp)


## 物件开头时刻的一拍时长（秒）。长按、空域与禁区的 tick 划分和阈值都只用开头
## 时刻的拍长；中段 BPM 变化只通过谱面时间里的实际时长进入判定。
func beat_sec_at(seconds: float) -> float:
	return RUN_RULES_SCRIPT.beat_sec_at(timing, seconds)


## 地面长按的 tick 观测时间窗，返回 [开始秒, 结束秒] 数组，绝对歌曲时间、左闭右开。
## 设 B 为开头时刻一拍时长，D 为长按实际时长。每 0.5B 均匀切一个完整 tick，
## 从 head 连续排到 tail；末尾不足 0.5B 的余量不设置 tick。
func hold_tick_windows(head_sec: float, tail_sec: float) -> Array:
	return RUN_RULES_SCRIPT.hold_tick_windows(timing, head_sec, tail_sec)


## 空域 / 禁区的 tick 观测时间窗，返回 [开始秒, 结束秒] 数组，绝对歌曲时间、左闭右开。
## 开头时刻一拍时长的每半拍为一个窗口，从物件开始均匀切分；最后不足半拍的
## 余量也单独成为一个 tick，结束时刻截到物件末端。
func sky_tick_windows(start_sec: float, end_sec: float) -> Array:
	return RUN_RULES_SCRIPT.sky_tick_windows(timing, start_sec, end_sec)


## 归一化横向余量（原版 0.02）换算到播放器的世界坐标。
## 合法区随轨道总宽度放大，余量按同一比例换算。
func sky_margin_world() -> float:
	return SKY_MARGIN_NORM * (TrackGeometry.SKY_MAX_X - TrackGeometry.SKY_MIN_X) \
		* _sky_scale


## 当前分数：由整数权重与各档数量一次算出
##  基础分 = 1e8 × (2·Exact+ + 2·Exact + 1·Near) / (2·判定点) + Exact+ 个数
##  最终分 = 基础分 × 倍速练习倍率^0.6
func score_value() -> float:
	return _score.score_value(practice_rate)


## 实时准度：已判定点的准度总和除以已判定的判定点数，与倍速练习倍率无关。
func accuracy_value() -> float:
	return _score.accuracy()


## 结算总精准度：全部判定点的准度总和除以本局判定点总数，与倍速练习倍率无关。
func total_accuracy_value() -> float:
	return _score.total_accuracy()


## 判定飘字：从池里取一个节点，没有就新建；动画结束后由回调收回。
func show_judgement_popup(judgement: String, popup_position: Vector3) -> void:
	var display_color := Color.WHITE
	var text := judgement
	# 自动播放：飘字统一显示 autoplay
	if autoplay:
		text = "autoplay"
	else:
		match judgement:
			"Exact", "Exact+":
				display_color = Color.CYAN
			"Near":
				display_color = Color.LEMON_CHIFFON
			"Break":
				display_color = Color.RED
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
