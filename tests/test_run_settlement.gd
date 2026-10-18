extends SceneTree

## 整局对账自测（自动播放）：真实 game_main 场景跑完一整张合成谱面，
## 检查"实际产生的判定数量 == 打分用的总判定点"以及满分链路。
## 这条用例覆盖新手写过的判定点生成（半拍网格 + 末尾补点）与四类物件的收尾。
## 运行：godot --headless --path <项目> --script res://tests/test_run_settlement.gd

class Runner extends Node:
	var failures := 0
	var cases := 0
	var frame := 0
	var game: Node = null
	var clock := 0.0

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
		if frame == 1:
			game = load("res://Scenes/game_main.tscn").instantiate()
			add_child(game)
			get_tree().paused = false
			game.chart_info = _chart()
			game.ui.set_autoplay(true)
			game._start_run()
			check("开局：模式 = PLAYING", game.mode == game.Mode.PLAYING, str(game.mode))
			clock = game.song_position_sec
			return
		if frame > 1 and game != null and game.mode == game.Mode.PLAYING:
			clock += 1.0 / 120.0
			game.song_position_sec = clock
			game._anchor_clock()
			game._process(0.0)
			return
		if game == null:
			return
		# 已进结算
		var total := 0
		for key in game.counts:
			total += int(game.counts[key])
		check("结算：判定数量 == 总判定点",
			total == game.judge_point_count, "%d vs %d" % [total, game.judge_point_count])
		check("结算：全部 Exact+（自动播放）",
			int(game.counts["Exact+"]) == game.judge_point_count, str(game.counts))
		var exact_label: Label = game.ui._result_rows["Exact+"]
		check("结算：自动播放的 Exact+ 显示实际数量",
			exact_label.text == "Exact+：%d" % game.judge_point_count,
			exact_label.text)
		for verdict in ["Exact", "Near", "Break"]:
			check("结算：自动播放的 %s 显示 autoplay" % verdict,
				game.ui._result_rows[verdict].text == "%s：autoplay" % verdict,
				game.ui._result_rows[verdict].text)
		check("结算：分数 = 1e8 + Exact+ 个数",
			absf(game.score_value() - (100000000.0 + float(game.judge_point_count))) < 0.5,
			str(game.score_value()))
		check("结算：没有残留未判物件", not game._has_unjudged_objects())
		check("判定点总数与独立算出的期望一致（含 1ms 超短空域不建点）",
			game.judge_point_count == _expected_points(), "%d vs %d" % [
				game.judge_point_count, _expected_points()])
		print("== 用例 %d 个，失败 %d 个 ==" % [cases, failures])
		get_tree().quit(1 if failures > 0 else 0)

	## 独立按原版 `_pb` 的规则算一遍总判定点：
	## 半拍网格上的点 + 末尾补点（离网格点 <2ms 不补，<2ms 的物件一个点都没有），
	## 长按另加"开头点击"。
	func _expected_points() -> int:
		var total := 0
		var chart := _chart()
		var timing := TimingMap.new(chart["timing"])
		for entry in chart["taps"]:
			total += 1
		for entry in chart["holds"]:
			total += 1 + _tick_count(timing, float(entry[0]), float(entry[0]) + float(entry[3]))
		for key in ["regions", "forbiddens"]:
			for entry in chart[key]:
				total += _tick_count(timing, float(entry[0]), float(entry[1]))
		for entry in chart["slides"]:
			total += 1
		return total

	func _tick_count(timing: TimingMap, head: float, tail: float) -> int:
		var duration := tail - head
		if duration <= 0.0:
			return 0
		var bpm := timing.bpm_at(head)
		if bpm >= 249.99:
			bpm *= 0.5
		var tick := 0.5 * 60.0 / maxf(1e-6, bpm)
		var count := 0
		var offset := 0.0
		while duration + 1e-9 >= offset + tick:
			offset += tick
			count += 1
		if duration - offset >= 0.002 - 1e-9:
			count += 1
		return count

	## 合成谱面：覆盖单键 / 多轨长按 / 空域 / 禁区 / 滑键 + BPM 变化
	func _chart() -> Dictionary:
		var region := [[13.0, -1.0, 1.0, "linear"], [14.0, -0.5, 2.0, "linear"]]
		var forbidden := [[15.0, -2.0, -0.5, "linear"], [15.4, -1.5, 0.0, "linear"]]
		# 超短空域（1ms < 2ms）：原版 `_pb` 不建任何判定点，这一条不该产生判定
		var tiny := [[13.5, -0.5, 0.5, "linear"], [13.501, -0.5, 0.5, "linear"]]
		return {
			"timing": [[0.0, 120.0, 4], [12.0, 260.0, 4]],
			"speed_groups": [],
			"taps": [[10.0, 1, 1, 0], [16.0, 3, 5, 0]],
			"holds": [[11.0, 0, 2, 1.5, 0], [17.0, 4, 4, 0.15, 0]],
			"regions": [[13.0, 14.0, region, 0], [13.5, 13.501, tiny, 0]],
			"forbiddens": [[15.0, 15.4, forbidden, 0]],
			"slides": [[16.5, 0.5, 0.5, 1, 0]],
			"audio_path": "",
			"first_time": 10.0, "last_time": 17.15, "note_count": 8,
		}


func _initialize() -> void:
	var runner := Runner.new()
	runner.name = "SettlementTest"
	root.add_child(runner)
