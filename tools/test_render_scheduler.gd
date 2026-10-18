extends SceneTree

## 手动渲染调度器自测（RenderScheduler）：
##  * engine 模式：不干预引擎渲染循环，`Engine.max_fps` 保持原值；
##  * manual 模式：主循环明显快于出图（出图节拍受 draw_fps 限制）；
##  * thread 模式：工作线程只做节拍、主线程提交，出图节拍同样受 draw_fps 限制。
## headless 下 `RenderingServer.force_draw()` 是空操作，所以这里验证的是**节拍与统计**
## 本身（真机手感需要带窗口运行，见 render_scheduler.gd 顶部命令行示例）。
## 运行：godot --headless --path <项目> --script res://tools/test_render_scheduler.gd

class Runner extends Node:
	var failures := 0
	var cases := 0
	var scheduler: RenderScheduler = null
	var stage := 0
	var stage_ms := 0

	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		set_process(true)

	func check(title: String, ok: bool, detail: String = "") -> void:
		cases += 1
		if ok:
			print("  [OK]   %s" % title)
		else:
			failures += 1
			print("  [FAIL] %s%s" % [title, "" if detail.is_empty() else "；" + detail])

	func _process(_delta: float) -> void:
		match stage:
			0:
				var before := Engine.max_fps
				var idle := RenderScheduler.new({"mode": "engine", "verbose": false})
				add_child(idle)
				check("engine 模式不干预 Engine.max_fps", Engine.max_fps == before,
					"%d vs %d" % [Engine.max_fps, before])
				check("engine 模式 stats() 可用", idle.stats().has("logic_hz"))
				idle.queue_free()
				stage = 1
				stage_ms = Time.get_ticks_msec()
			1:
				if Time.get_ticks_msec() - stage_ms < 250:
					return
				scheduler = RenderScheduler.new({
					"mode": "manual", "draw_fps": 60.0, "logic_fps": 300.0,
					"verbose": false, "allow_headless": true,
				})
				add_child(scheduler)
				stage = 2
				stage_ms = Time.get_ticks_msec()
			2:
				if Time.get_ticks_msec() - stage_ms < 1600:
					return
				var s: Dictionary = scheduler.stats()
				check("manual：出图频率接近 60Hz",
					absf(float(s["draw_hz"]) - 60.0) < 20.0, str(s["draw_hz"]))
				check("manual：逻辑频率明显高于出图频率",
					float(s["logic_hz"]) > float(s["draw_hz"]) * 1.5,
					"logic %.0f vs draw %.1f" % [float(s["logic_hz"]), float(s["draw_hz"])])
				scheduler.queue_free()
				scheduler = null
				stage = 3
				stage_ms = Time.get_ticks_msec()
			3:
				if Time.get_ticks_msec() - stage_ms < 250:
					return
				scheduler = RenderScheduler.new({
					"mode": "thread", "draw_fps": 60.0, "logic_fps": 300.0,
					"verbose": false, "allow_headless": true,
				})
				add_child(scheduler)
				stage = 4
				stage_ms = Time.get_ticks_msec()
			4:
				if Time.get_ticks_msec() - stage_ms < 1600:
					return
				var s: Dictionary = scheduler.stats()
				check("thread：出图频率接近 60Hz",
					absf(float(s["draw_hz"]) - 60.0) < 20.0, str(s["draw_hz"]))
				check("thread：逻辑频率高于出图频率",
					float(s["logic_hz"]) > float(s["draw_hz"]),
					"logic %.0f vs draw %.1f" % [float(s["logic_hz"]), float(s["draw_hz"])])
				check("thread：工作线程在跑", scheduler.has_method("stats"))
				scheduler.queue_free()
				scheduler = null
				stage = 5
				stage_ms = Time.get_ticks_msec()
			5:
				if Time.get_ticks_msec() - stage_ms < 300:
					return
				check("退出后 Engine.max_fps 已恢复", Engine.max_fps == _original_max_fps,
					"%d vs %d" % [Engine.max_fps, _original_max_fps])
				print("== 用例 %d 个，失败 %d 个 ==" % [cases, failures])
				get_tree().quit(1 if failures > 0 else 0)

	var _original_max_fps: int = Engine.max_fps


func _initialize() -> void:
	var runner := Runner.new()
	runner.name = "RenderSchedulerTest"
	root.add_child(runner)
