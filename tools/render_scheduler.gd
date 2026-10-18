class_name RenderScheduler
extends Node

## 可选的「手动渲染循环 + 独立绘制节拍」调度器。
##
## 默认（engine 模式）不接管绘制，使用引擎自带渲染循环；显式传入
## `--render-loop=manual|thread` 时由本调度器接管绘制。目的是让**主循环（输入泵 + 判定）**
## 跑得比显示刷新率快：输入时间戳的量化误差从"一帧"降到"一次迭代"。
##
## 关于线程（本机 Godot 4.7.2 实测结论）：
##  * `RenderingServer.force_draw()` **只允许主线程调用**。从 Thread 里调用只会打印
##    "Manually triggering the draw function from the RenderingServer can only be done
##    on the main thread."，并且一次都不会真正绘制（实测 20 次调用绘制计数 0）。
##  * 所以"绘制线程"在脚本层做不到。能做的是两层分离：
##      1) 引擎层：启动参数 `--render-thread separate`，GPU 侧工作交给引擎的渲染线程；
##      2) 本调度器 THREAD 模式：一个工作线程只负责**定时**（到点置一个请求位），
##         主线程在 `_process` 里看到请求后才真正提交这一帧。
##    即"独立节拍器可以独立，提交这一帧必须在主线程"。
##
## 用法（必须加 `--disable-render-loop`，否则引擎自己也会画一遍；本调度器会在启动时
## 自检；发现引擎仍在自动绘制时切换到 engine 模式，避免双重绘制）：
##   Godot --disable-render-loop --disable-vsync --render-thread separate \
##         --path <项目> res://tools/render_scheduler_main.tscn \
##         -- --render-loop=manual --draw-fps=60 --logic-fps=1000
##   （THREAD 模式使用 `thread`；不传 `--render-loop` 时为 engine 模式）
##
## 统计（每 LOG_INTERVAL_SEC 秒打印一次，也可用 stats() 取）：
##   logic_hz / draw_hz / draw_ms_avg / draw_ms_max / draw_gap_ms_max /
##   logic_gap_ms_max / blocked_ratio（主线程被绘制占用的时间比例）

enum Mode { ENGINE, MANUAL, THREAD }

## 启动自检：先等引导画面那几帧画完（settle），再测量一段时间看引擎是否还在自动出帧
const PROBE_SETTLE_SEC := 0.5
const PROBE_WINDOW_SEC := 0.25
## 统计打印间隔
const LOG_INTERVAL_SEC := 5.0

var mode: Mode = Mode.ENGINE
## 目标出图频率（0 = 跟随显示器刷新率）
var draw_fps: float = 0.0
## 主循环迭代率上限（0 = 不限速）
var logic_fps: float = 1000.0
## 是否打印统计
var verbose: bool = true
## 是否保留 vsync（默认关掉，否则每次 force_draw 都会等 vsync，把主线程卡住）
var keep_vsync: bool = false
## 允许在 headless 下也跑手动模式（只有自测用）
var allow_headless: bool = false

var _config: Dictionary = {}
var _original_max_fps: int = 0
var _original_vsync: int = DisplayServer.VSYNC_ENABLED
var _restore_engine := false

# --- 统计 ---
var _logic_frames: int = 0
var _draw_count: int = 0
var _draw_usec_total: int = 0
var _draw_usec_max: int = 0
var _draw_gap_usec_max: int = 0
var _logic_gap_usec_max: int = 0
var _last_logic_usec: int = 0
var _last_draw_usec: int = 0
## 下一次该出图的绝对时刻：手动模式用它做节拍，避免"每次重新计时"累积漂移
var _next_draw_usec: int = 0
var _window_start_usec: int = 0
var _last_log_usec: int = 0
## 自检阶段：0 = 等启动抖动结束，1 = 测量窗口，2 = 已完成
var _probe_phase: int = 0
var _probe_phase_until_usec: int = 0
## 测量窗口开始时"引擎已出帧数"（Engine.get_frames_drawn()）——
## 手动模式下这个计数必须**保持不增长**，否则说明 --disable-render-loop 没生效。
var _probe_frames_at_start: int = -1

# --- 工作线程（只做节拍）---
var _thread: Thread = null
var _mutex: Mutex = Mutex.new()
var _thread_stop: bool = false
var _draw_request: bool = false


func _init(config: Dictionary = {}) -> void:
	_config = config
	name = "RenderScheduler"
	process_mode = Node.PROCESS_MODE_ALWAYS     # 菜单暂停时也要继续出图


## 解析 `-- <key>=<value>` 形式的用户参数（引擎自己的参数读不到，只能读 `--` 之后的）
static func parse_args(args: PackedStringArray) -> Dictionary:
	var out: Dictionary = {}
	for arg in args:
		if not arg.begins_with("--"):
			continue
		var parts := arg.substr(2).split("=", true, 1)
		var key := parts[0]
		var value := parts[1] if parts.size() > 1 else "1"
		match key:
			"render-loop":
				out["mode"] = value
			"draw-fps":
				out["draw_fps"] = float(value)
			"logic-fps":
				out["logic_fps"] = float(value)
			"render-stats":
				out["verbose"] = value != "0"
			"keep-vsync":
				out["keep_vsync"] = value != "0"
			"allow-headless":
				out["allow_headless"] = value != "0"
	return out


func _ready() -> void:
	mode = _mode_from_string(str(_config.get("mode", "engine")))
	draw_fps = float(_config.get("draw_fps", 0.0))
	logic_fps = float(_config.get("logic_fps", 1000.0))
	verbose = bool(_config.get("verbose", true))
	keep_vsync = bool(_config.get("keep_vsync", false))
	allow_headless = bool(_config.get("allow_headless", false))
	if draw_fps <= 0.0:
		var hz := DisplayServer.screen_get_refresh_rate()
		draw_fps = hz if hz > 0.0 else 60.0
	_window_start_usec = Time.get_ticks_usec()
	_last_log_usec = _window_start_usec
	_last_logic_usec = _window_start_usec
	_probe_phase_until_usec = _window_start_usec + int(PROBE_SETTLE_SEC * 1e6)
	# 显式给了 --logic-fps 时，无论哪种模式都按它限速（便于 A/B 对比实验）
	if _config.has("logic_fps"):
		_original_max_fps = Engine.max_fps
		_restore_engine = true
		Engine.max_fps = int(logic_fps) if logic_fps > 0.0 else 0
	if mode == Mode.ENGINE:
		return
	if DisplayServer.get_name() == "headless" and not allow_headless:
		_fallback("headless 下没有真实绘制，手动渲染循环无意义")
		return
	# 保存当前引擎设置，退出或切换模式时恢复
	if not _restore_engine:
		_original_max_fps = Engine.max_fps
	_original_vsync = DisplayServer.window_get_vsync_mode()
	_restore_engine = true
	Engine.max_fps = int(logic_fps) if logic_fps > 0.0 else 0
	if not keep_vsync:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	if mode == Mode.THREAD:
		_start_worker()


func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	if _last_logic_usec > 0:
		_logic_gap_usec_max = maxi(_logic_gap_usec_max, now - _last_logic_usec)
	_last_logic_usec = now
	_logic_frames += 1
	if mode == Mode.ENGINE:
		_maybe_log(now)
		return
	# 启动自检：先等引导画面出帧结束，再测一小段，看引擎是否还在自动出帧。
	# 手动模式下 `Engine.get_frames_drawn()` 必须保持不增长，否则说明
	# `--disable-render-loop` 没生效（这时再手动绘制就会重复出帧）。
	if _probe_phase == 0:
		if now < _probe_phase_until_usec:
			_maybe_log(now)
			return
		_probe_frames_at_start = Engine.get_frames_drawn()
		_probe_phase = 1
		_probe_phase_until_usec = now + int(PROBE_WINDOW_SEC * 1e6)
		_maybe_log(now)
		return
	if _probe_phase == 1:
		if now < _probe_phase_until_usec:
			_maybe_log(now)
			return
		if Engine.get_frames_drawn() != _probe_frames_at_start:
			_fallback("引擎仍在自动出帧（启动参数缺少 --disable-render-loop）")
			return
		_probe_phase = 2
		_log("自检通过：引擎渲染循环已关闭；mode=%s draw_fps=%.1f logic_fps=%s vsync=%s"
			% [Mode.keys()[mode], draw_fps,
				("不限" if logic_fps <= 0.0 else "%.0f" % logic_fps),
				DisplayServer.window_get_vsync_mode()])
		_reset_window(now)      # 统计从"真正开始手动绘制"这一刻算起，别把启动阶段算进去
		_next_draw_usec = now + (int(1000000.0 / draw_fps) if draw_fps > 0.0 else 0)
		_maybe_log(now)
		return
	var due := false
	match mode:
		Mode.MANUAL:
			due = draw_fps <= 0.0 or now >= _next_draw_usec
		Mode.THREAD:
			_mutex.lock()
			due = _draw_request
			_draw_request = false
			_mutex.unlock()
	if due:
		_do_draw(now)
	_maybe_log(now)


## 真正提交一帧（必须在主线程）
func _do_draw(now: int) -> void:
	var started := Time.get_ticks_usec()
	RenderingServer.force_draw()
	var cost := Time.get_ticks_usec() - started
	_draw_count += 1
	_draw_usec_total += cost
	_draw_usec_max = maxi(_draw_usec_max, cost)
	if _last_draw_usec > 0:
		_draw_gap_usec_max = maxi(_draw_gap_usec_max, now - _last_draw_usec)
	_last_draw_usec = now
	if draw_fps > 0.0:
		var period := int(1000000.0 / draw_fps)
		if _next_draw_usec <= 0 or _next_draw_usec < now - period:
			_next_draw_usec = now + period     # 落后太多就重新对齐，不做补偿式连发
		else:
			_next_draw_usec += period


func stats() -> Dictionary:
	var now := Time.get_ticks_usec()
	var span := maxf(0.000001, float(now - _window_start_usec) * 1e-6)
	return {
		"mode": Mode.keys()[mode],
		"span_sec": span,
		"logic_hz": float(_logic_frames) / span,
		"draw_hz": float(_draw_count) / span,
		"draw_ms_avg": (float(_draw_usec_total) / maxf(1.0, float(_draw_count))) * 1e-3,
		"draw_ms_max": float(_draw_usec_max) * 1e-3,
		"draw_gap_ms_max": float(_draw_gap_usec_max) * 1e-3,
		"logic_gap_ms_max": float(_logic_gap_usec_max) * 1e-3,
		"blocked_ratio": float(_draw_usec_total) / maxf(1.0, float(now - _window_start_usec)),
	}


func _maybe_log(now: int) -> void:
	if not verbose:
		return
	if now - _last_log_usec < int(LOG_INTERVAL_SEC * 1e6):
		return
	_last_log_usec = now
	var s := stats()
	_log("logic %.0f Hz | draw %.1f Hz（平均 %.2f ms / 峰值 %.2f ms，间隔峰值 %.1f ms）| 主线程被绘制占用 %.1f%% | 逻辑间隔峰值 %.1f ms"
		% [float(s["logic_hz"]), float(s["draw_hz"]), float(s["draw_ms_avg"]),
			float(s["draw_ms_max"]), float(s["draw_gap_ms_max"]),
			float(s["blocked_ratio"]) * 100.0, float(s["logic_gap_ms_max"])])
	_reset_window(now)


## 每个统计窗口重新计数，便于逐段对比
func _reset_window(now: int) -> void:
	_window_start_usec = now
	_last_log_usec = now
	_logic_frames = 0
	_draw_count = 0
	_draw_usec_total = 0
	_draw_usec_max = 0
	_draw_gap_usec_max = 0
	_logic_gap_usec_max = 0


func _fallback(reason: String) -> void:
	_warn("切换到 engine 模式：%s" % reason)
	if _restore_engine:
		Engine.max_fps = _original_max_fps
		DisplayServer.window_set_vsync_mode(_original_vsync)
		_restore_engine = false
	mode = Mode.ENGINE


func _start_worker() -> void:
	_thread = Thread.new()
	var err := _thread.start(_worker_loop)
	if err != OK:
		_thread = null
		_warn("工作线程启动失败（err=%d），THREAD 模式退回 MANUAL" % err)
		mode = Mode.MANUAL


## 工作线程只做一件事：按 draw_fps 的节拍把"该画一帧了"告诉主线程。
## 这里**不能**直接调 force_draw()：Godot 明确要求它在主线程执行。
func _worker_loop() -> void:
	var period_usec := 0
	if draw_fps > 0.0:
		period_usec = maxi(1, int(1000000.0 / draw_fps))
	var next := Time.get_ticks_usec()
	while true:
		_mutex.lock()
		var stop := _thread_stop
		_mutex.unlock()
		if stop:
			return
		if period_usec <= 0:
			OS.delay_usec(500)
			continue
		var now := Time.get_ticks_usec()
		if now >= next:
			_mutex.lock()
			_draw_request = true
			_mutex.unlock()
			next += period_usec
			if next < now:
				next = now + period_usec
		else:
			OS.delay_usec(int(mini(500, next - now)))


func _exit_tree() -> void:
	if _thread != null:
		_mutex.lock()
		_thread_stop = true
		_mutex.unlock()
		_thread.wait_to_finish()
		_thread = null
	if _restore_engine:
		Engine.max_fps = _original_max_fps
		DisplayServer.window_set_vsync_mode(_original_vsync)
		_restore_engine = false


static func _mode_from_string(value: String) -> Mode:
	match value.to_lower():
		"manual":
			return Mode.MANUAL
		"thread":
			return Mode.THREAD
	return Mode.ENGINE


func _log(message: String) -> void:
	print("[渲染调度] ", message)


func _warn(message: String) -> void:
	push_warning("[渲染调度] " + message)
	print("[渲染调度][警告] ", message)
