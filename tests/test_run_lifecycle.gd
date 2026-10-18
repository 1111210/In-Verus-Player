extends SceneTree

## 跨局状态回归：重开一局时 6 条轨道时间线必须清空 ——
## 否则新一局的按键记录会因为"时间倒流"被丢弃，而长按判定仍然查到上一局的按键
## （表现：重开一局后完全不按键也能拿 Exact+）。
## 运行：godot --headless --path <项目> --script res://tests/test_run_lifecycle.gd
##
## 这个用例必须跑真实的 game_main 场景：它验证的是"局与局之间"的生命周期，
## 纯逻辑单测（HoldJudge / ArcJudge / SlideJudge）覆盖不到。
## 场景初始化在 _initialize() 里还没完成（root 尚未接上 tree），所以要在第一帧里跑。

class Runner extends Node:
	var failures := 0
	var cases := 0
	var frame := 0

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
		frame += 1
		if frame > 1:
			return
		var game: Node = load("res://Scenes/game_main.tscn").instantiate()
		add_child(game)                       # 本用例里 game 直接挂在 Runner 下
		get_tree().paused = false             # _ready 会把菜单阶段暂停的树留着

		# ---- 结算条件：歌曲与谱面必须都结束 ----
		game._last_note_time = 10.0
		game.song_position_sec = 12.0
		game._silent_clock = false
		game._song_finished = false
		check("谱面已结束", game._chart_has_ended())
		check("歌曲尚未结束时不算播放结束", not game._song_has_ended())
		check("歌曲尚未结束时不满足结算条件", not game._should_finish_run())
		game.mode = game.Mode.PLAYING
		game.is_playing = true
		game._process(0.0)
		check("歌曲未结束时不提前结算", game.mode == game.Mode.PLAYING and game.is_playing)
		game.music_player.finished.emit()
		check("歌曲自然播放完毕后记录结束", game._song_finished)
		check("歌曲与谱面均结束后满足结算条件", game._should_finish_run())

		game.chart_info = {
			"timing": [[0.0, 120.0, 4]],
			"speed_groups": [],
			"taps": [], "holds": [[10.0, 0, 2.0]],
			"regions": [], "forbiddens": [], "slides": [],
			"audio_path": "",
			"first_time": 10.0, "last_time": 12.0, "note_count": 1,
		}
		game._start_run()

		# ---- 局 1：写入一条按键轨迹（等价于玩家按了第 0 轨） ----
		game.track_keys[0].record(9.98, true)
		game.track_keys[0].record(12.0, false)
		var run1: String = game.track_history(0).describe()
		check("局 1 的按键轨迹已记录", run1 != "", run1)

		# ---- 重开一局 ----
		game._start_run()
		var cleared := true
		for history in game.track_keys:
			if history.describe() != "":
				cleared = false
		check("重开后 6 条轨道时间线全部清空", cleared)

		# ---- 局 2：空时间线不该让长按白拿上一局的分 ----
		var judge := HoldJudge.new()
		judge.setup(game.judgement_ticks(10.0, 12.0), 10.0)
		var lanes := HoldLaneState.new()
		lanes.setup(game.track_keys, 0, 0)
		var now := 9.0
		while now < 12.1:
			judge.step(now, lanes)
			now += 0.01
		judge.finish(12.0, lanes)
		check("局 2 长按头判 = Break", judge.head_verdict == "Break", judge.head_verdict)
		var all_break := true
		for verdict in judge.verdicts:
			if verdict != "Break":
				all_break = false
		check("局 2 各判定区间全部 Break", all_break, str(judge.verdicts))

		# ---- 精确时钟（帧内时间）的基本不变量 ----
		var precise: float = game.song_time_now()
		check("song_time_now() ≥ song_position_sec",
			precise >= game.song_position_sec - 1e-9,
			"%.6f vs %.6f" % [precise, game.song_position_sec])
		check("song_time_now() 不超过安全阀",
			precise <= game.song_position_sec + game.CLOCK_EXTRAPOLATION_LIMIT + 1e-9)

		print("== 用例 %d 个，失败 %d 个 ==" % [cases, failures])
		get_tree().quit(1 if failures > 0 else 0)


func _initialize() -> void:
	var runner := Runner.new()
	runner.name = "LifecycleTest"
	root.add_child(runner)
