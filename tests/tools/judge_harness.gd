extends SceneTree

## 判定回归工具。
##
## 用法：godot --headless --path <项目> --script res://tests/tools/judge_harness.gd -- <种子> <输出json路径> [fine]
##   fine = 用 1/600 s 的细步长再跑一遍（核对判定对帧率的敏感度）
##
## 做法：
##   1. 用固定种子随机生成一份"临时谱面"（单键/长按/空域/禁区/滑键 + BPM 变化）
##      和一条随机操作序列（6 轨按键 + 鼠标轨迹，全部落在 1/120 s 网格上）；
##   2. 用工具自己控制的时钟驱动**真实的 game_main 场景**（delta 固定为 0，
##      不依赖真实时间，因此完全可复现）；
##   3. 记录每一次判定（飘字档位 + 飘字位置 + 步进时刻）并写成 JSON。
##
## 同一批种子可重复运行，并逐条比较生成的 JSON 输出。

const DT := 1.0 / 120.0


class Driver extends Node:
	# 内嵌类看不到外层脚本的常量，这里重新声明一份
	const LANE_KEYS := [KEY_SHIFT, KEY_A, KEY_S, KEY_D, KEY_F, KEY_SPACE]

	var game: Node
	var scenario: Dictionary
	var out_path := ""
	var step_dt := 1.0 / 120.0
	var frame := -1                 # -1 = 还没建场景（第一帧里建）
	var key_index := 0
	var records: Array = []
	var seen := {}
	var done := false

	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		process_priority = -100     # 抢在 game_main 及其子节点之前更新
		set_process(true)

	func _process(_delta: float) -> void:
		if frame < 0:
			# 第一帧：树已就绪，这时才能真正开局（_initialize 里 root 还没接上 tree）
			frame = 0
			game = load("res://Scenes/game_main.tscn").instantiate()
			get_tree().root.add_child(game)
			game.set_process(false)             # 时钟由工具控制，禁止引擎自己推进
			game.chart_info = scenario["chart"]
			game._start_run()
			return
		if done:
			return
		var t: float = float(frame) * step_dt
		# 1) 把时钟钉死在这一步（_process(0.0) 不会再推进它）
		game.song_position_sec = t
		game._anchor_clock()
		# 2) 模拟"帧首送达"的键盘事件与鼠标位置
		_inject_keys(t)
		game.sky_cursor.position.x = _mouse_at(t)
		# 3) 手动步进主程序（delta = 0：时钟不变，只做派发/激活）
		game._process(0.0)
		# 4) 收集本步新产生的判定飘字
		_collect(t)
		frame += 1
		if t >= float(scenario["end_time"]):
			_finish()

	func _inject_keys(t: float) -> void:
		var events: Array = scenario["key_events"]
		while key_index < events.size() and float(events[key_index][0]) <= t + 1e-9:
			var ev := InputEventKey.new()
			ev.physical_keycode = LANE_KEYS[int(events[key_index][1])]
			ev.pressed = bool(events[key_index][2])
			game._input(ev)
			key_index += 1

	func _mouse_at(t: float) -> float:
		var path: Array = scenario["mouse_path"]      # [[时间, x], ...] 线性插值
		if t <= float(path[0][0]):
			return float(path[0][1])
		for i in range(path.size() - 1):
			var t0: float = float(path[i][0])
			var t1: float = float(path[i + 1][0])
			if t >= t0 and t <= t1:
				var k: float = 0.0 if t1 <= t0 else (t - t0) / (t1 - t0)
				return lerpf(float(path[i][1]), float(path[i + 1][1]), k)
		return float(path[path.size() - 1][1])

	func _collect(t: float) -> void:
		var found: Array = []
		for i in game.get_child_count():
			var node := game.get_child(i)
			if node is Label3D and node.has_method("show_judgement"):
				var id := node.get_instance_id()
				if seen.has(id):
					continue
				seen[id] = true
				found.append({
					"t": snappedf(t, 0.0001),
					"v": str(node.text),
					"x": snappedf(node.position.x, 0.0001),
				})
		# 同一帧内多条判定：按位置排序，避免与创建顺序耦合
		found.sort_custom(func(a, b): return str(a) < str(b))
		records.append_array(found)

	func _finish() -> void:
		done = true
		var file := FileAccess.open(out_path, FileAccess.WRITE)
		if file == null:
			print("!! 无法写入 ", out_path)
			get_tree().quit(1)
			return
		file.store_string(JSON.stringify(records, "  "))
		file.close()
		print("判定条数: %d -> %s" % [records.size(), out_path])
		get_tree().quit(0)


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var seed_value := int(args[0]) if args.size() > 0 else 12345
	var out_path := str(args[1]) if args.size() > 1 else "judge_out.json"
	var scenario := _build_scenario(seed_value)
	var driver := Driver.new()
	driver.scenario = scenario
	driver.out_path = out_path
	if args.size() > 2 and str(args[2]) == "fine":
		driver.step_dt = 1.0 / 600.0          # 细步长重跑：核对判定对帧率的敏感度
	root.add_child(driver)


# ------------------------------------------------------------------ 场景生成
func _build_scenario(seed_value: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var chart := {
		"timing": [[0.0, 120.0, 4], [4.0, 180.0, 3]],
		"speed_groups": [{"id": 0, "name": "默认", "segments": [[0.0, 1.0]]}],
		"taps": [], "holds": [], "regions": [], "forbiddens": [], "slides": [],
		"audio_path": "",
	}
	var last_time := 9.0

	# --- 长按先排：记录"头部 ±0.35s"禁区，后面的单键避开（编辑器也不允许这种重叠）---
	var hold_guard: Array = []
	for i in rng.randi_range(2, 3):
		var lane := rng.randi_range(0, 5)
		var start := _snap(rng.randf_range(1.5, 6.5))
		var dur := _snap(rng.randf_range(0.5, 1.6))
		chart["holds"].append([start, lane, lane, dur])
		hold_guard.append([lane, start - 0.35, start + 0.35])
		last_time = maxf(last_time, start + dur + 0.5)

	# --- 单键 / 多轨按键 ---
	var placed := 0
	var guard := 0
	while placed < 14 and guard < 800:
		guard += 1
		var lane := rng.randi_range(0, 5)
		var t := _snap(rng.randf_range(1.0, 8.5))
		var ok := true
		for w in hold_guard:
			if int(w[0]) == lane and t >= float(w[1]) and t <= float(w[2]):
				ok = false
		for tap in chart["taps"]:
			if int(tap[1]) == lane and absf(float(tap[0]) - t) < 0.08:
				ok = false
		if ok:
			if rng.randf() < 0.2:
				var lane_end := mini(5, lane + rng.randi_range(1, 2))
				chart["taps"].append([t, lane, lane_end])
				for l in range(lane, lane_end + 1):
					hold_guard.append([l, t - 0.35, t + 0.35])
			else:
				chart["taps"].append([t, lane])
				hold_guard.append([lane, t - 0.35, t + 0.35])
			placed += 1

	# --- 空域 / 禁区：2~3 个关键点的飘带 ---
	for i in 2:
		chart["regions"].append(_make_region(rng, 1.2, 8.0))
	for i in 1:
		chart["forbiddens"].append(_make_region(rng, 1.2, 8.0))

	# --- 滑键 ---
	for i in 3:
		var t := _snap(rng.randf_range(1.0, 8.5))
		var center := rng.randf_range(-2.5, 2.5)
		var width := rng.randf_range(0.6, 2.5)
		var direction := 1 if rng.randf() < 0.5 else -1
		chart["slides"].append([t, center, width, direction])

	# --- 键盘操作序列：每轨独立的按下/抬起对 ---
	var key_events: Array = []
	for lane in 6:
		var t := 0.8
		while t < 9.0:
			if rng.randf() < 0.6:
				var dur := _snap(rng.randf_range(0.04, 0.45))
				key_events.append([_snap(t), lane, true])
				key_events.append([_snap(t + dur), lane, false])
				t += dur + rng.randf_range(0.03, 0.4)
			else:
				t += rng.randf_range(0.05, 0.35)
	key_events.sort_custom(func(a, b): return float(a[0]) < float(b[0]))

	# --- 鼠标轨迹：每 0.15~0.35s 一个路点，路点之间线性插值（只是场景生成方式）---
	var mouse_path: Array = [[0.0, 0.0]]
	var x := 0.0
	var t := 0.0
	while t < 9.0:
		t += rng.randf_range(0.15, 0.35)
		x = clampf(x + rng.randf_range(-2.0, 2.0), -3.5, 3.5)
		mouse_path.append([t, x])
	mouse_path.append([t + 1.0, x])

	# 把所有"物件时间"整体错开 2.1ms：物件时间与操作时间都落在 1/120s 网格上时，
	# 误差会正好落在 25/50/125/300ms 这些窗口边界上，微秒级抖动就能翻转档位。
	# 错开之后最近的边界余量也有 2ms，比对结果就完全可复现。
	var off := 0.0021
	for key in ["taps", "holds", "slides"]:
		for entry in chart[key]:
			entry[0] = float(entry[0]) + off
	for key in ["regions", "forbiddens"]:
		for entry in chart[key]:
			entry[0] = float(entry[0]) + off
			entry[1] = float(entry[1]) + off
			for kp in entry[2]:
				kp[0] = float(kp[0]) + off
	_attach_chart_metadata(chart)

	return {
		"chart": chart,
		"key_events": key_events,
		"mouse_path": mouse_path,
		"end_time": last_time + 0.8,
	}


func _attach_chart_metadata(chart: Dictionary) -> void:
	var first := INF
	var last := 0.0
	for entry in chart["taps"]:
		first = minf(first, float(entry[0]))
		last = maxf(last, float(entry[0]))
	for entry in chart["holds"]:
		first = minf(first, float(entry[0]))
		var duration := float(entry[3]) if entry.size() >= 5 else float(entry[2])
		last = maxf(last, float(entry[0]) + duration)
	for key in ["regions", "forbiddens"]:
		for entry in chart[key]:
			first = minf(first, float(entry[0]))
			last = maxf(last, float(entry[1]))
	for entry in chart["slides"]:
		first = minf(first, float(entry[0]))
		last = maxf(last, float(entry[0]))
	chart["first_time"] = 0.0 if first == INF else first
	chart["last_time"] = maxf(last, float(chart["first_time"]))
	chart["note_count"] = chart["taps"].size() + chart["holds"].size() \
		+ chart["regions"].size() + chart["forbiddens"].size() \
		+ chart["slides"].size()


func _snap(value: float) -> float:
	return snappedf(value, DT)


func _mouse_at(scenario: Dictionary, t: float) -> float:
	var path: Array = scenario["mouse_path"]
	if t <= float(path[0][0]):
		return float(path[0][1])
	for i in range(path.size() - 1):
		var t0: float = float(path[i][0])
		var t1: float = float(path[i + 1][0])
		if t >= t0 and t <= t1:
			var k: float = 0.0 if t1 <= t0 else (t - t0) / (t1 - t0)
			return lerpf(float(path[i][1]), float(path[i + 1][1]), k)
	return float(path[path.size() - 1][1])


func _make_region(rng: RandomNumberGenerator, t_min: float, t_max: float) -> Array:
	var start := _snap(rng.randf_range(t_min, t_max))
	var end := _snap(start + rng.randf_range(0.8, 2.0))
	var key_points: Array = []
	var count := rng.randi_range(2, 3)
	for i in count + 1:
		var t: float = lerpf(start, end, float(i) / float(count))
		var left: float = rng.randf_range(-3.4, 1.5)
		var right: float = clampf(left + rng.randf_range(0.8, 3.0), left + 0.2, 3.4)
		key_points.append([t, left, right, "linear"])
	return [start, end, key_points]
