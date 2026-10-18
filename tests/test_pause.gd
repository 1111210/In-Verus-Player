extends SceneTree

## 暂停、倒计时恢复、重试清零和返回主菜单的整场景回归。

class Runner extends Node:
	class AudioProbe extends Node:
		var stream = null
		var stream_paused: bool = false
		var seek_calls: int = 0

		func play() -> void:
			pass

		func stop() -> void:
			pass

		func seek(_position: float) -> void:
			seek_calls += 1

		func get_playback_position() -> float:
			return 0.0

	var failures := 0
	var cases := 0
	var frame := 0
	var game: Node
	var audio_probe: AudioProbe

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
		game = load("res://Scenes/game_main.tscn").instantiate()
		add_child(game)
		get_tree().paused = false
		game.chart_info = _chart()
		game.chart_delay_ms = 4500.0
		game._start_run()
		check("正谱面延迟增加谱面前置时间",
			absf(game.song_position_sec - 2.5) < 1e-9,
			str(game.song_position_sec))
		audio_probe = AudioProbe.new()
		add_child(audio_probe)
		game.music_player = audio_probe
		game._silent_clock = false

		var pause_time: float = game.song_position_sec
		var escape := InputEventAction.new()
		escape.action = "ui_cancel"
		escape.pressed = true
		game.ui._unhandled_input(escape)
		check("Esc 进入暂停", game.mode == game.Mode.PAUSED and game.is_paused())
		check("暂停时游戏树冻结", get_tree().paused)
		check("暂停界面可见", game.ui._pause_panel.visible)
		game._process(5.0)
		check("暂停时谱面计时不推进",
			absf(game.song_position_sec - pause_time) < 1e-9,
			"%.6f vs %.6f" % [game.song_position_sec, pause_time])
		check("暂停时音频保持冻结", audio_probe.stream_paused)

		game.ui.resume_requested.emit()
		check("返回等待固定为 3 秒",
			absf(game.ui._resume_countdown_remaining - 3.0) < 1e-9)
		check("倒计时显示两位小数",
			game.ui._pause_countdown_label.text == "3.00 秒后继续",
			game.ui._pause_countdown_label.text)
		check("倒计时期间音频保持暂停且不重新定位",
			audio_probe.stream_paused and audio_probe.seek_calls == 0)
		check("倒计时期间按钮禁用", game.ui._pause_resume_button.disabled)
		game.ui._process(4.6)
		check("倒计时结束后返回游戏", game.mode == game.Mode.PLAYING)
		check("返回后解除冻结", not get_tree().paused)
		check("恢复后解除音频暂停", not audio_probe.stream_paused)
		check("恢复时不重新定位音频", audio_probe.seek_calls == 0)
		check("恢复时谱面时间保持不变",
			absf(game.song_position_sec - pause_time) < 1e-9,
			"%.6f vs %.6f" % [game.song_position_sec, pause_time])

		game.chart_delay_ms = -5000.0
		game._start_run()
		check("负谱面延迟保持谱面起点",
			absf(game.song_position_sec - 7.0) < 1e-9,
			str(game.song_position_sec))
		game._pause_game()
		game.ui.resume_requested.emit()
		check("负谱面延迟仍固定等待 3 秒",
			absf(game.ui._resume_countdown_remaining - 3.0) < 1e-9)
		game.ui._process(3.1)

		game.apply_judgement("Exact+", Vector3.ZERO)
		game._pause_game()
		game.ui.retry_pressed.emit()
		var counts_cleared := true
		for verdict in game.counts:
			if int(game.counts[verdict]) != 0:
				counts_cleared = false
		check("重试清空判定数量", counts_cleared, str(game.counts))
		check("重试清空分数", game.score_units == 0 and game.score_display.scores == 0)
		check("重试重新开始", game.mode == game.Mode.PLAYING and not get_tree().paused)

		game._pause_game()
		game.ui.menu_pressed.emit()
		check("返回主菜单", game.mode == game.Mode.MENU and not game.is_playing)
		check("主菜单显示", game.ui._start_panel.visible and not game.ui._pause_panel.visible)
		check("主菜单保持菜单冻结", get_tree().paused)

		print("== 用例 %d 个，失败 %d 个 ==" % [cases, failures])
		get_tree().paused = false
		game.music_player.stop()
		game.music_player.stream = null
		audio_probe.free()
		game.free()
		for i in 3:
			await get_tree().process_frame
		get_tree().quit(1 if failures > 0 else 0)

	func _chart() -> Dictionary:
		return {
			"timing": [[0.0, 120.0, 4]],
			"speed_groups": [],
			"taps": [[10.0, 0, 0, 0]],
			"holds": [], "regions": [], "forbiddens": [], "slides": [],
			"audio_path": "",
			"first_time": 10.0, "last_time": 10.0, "note_count": 1,
		}


func _initialize() -> void:
	var runner := Runner.new()
	runner.name = "PauseTest"
	root.add_child(runner)
