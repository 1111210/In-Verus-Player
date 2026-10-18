extends SceneTree

## 地面长按判定自测（HoldJudge）—— 与原版 InFalsus 一致：
##  * 判定点 = 开头点击 1 个 + 半拍网格上的 tick（末尾离最后一个网格点 ≥2ms 才补）；
##  * 开头点击与单键同一套阶梯（25 / 50 / 100ms；>150ms 不派发；100…150ms 记 Break）；
##  * 每个 tick 的输入时刻：仍按住 → "现在"；已松手 → 该轨最近一次按下/抬起事件时刻；
##  * 档位只升不降（棘轮），Exact+ / Break 立刻落定，Near / Exact 先挂起等升档；
##  * 提前松手（还剩 >50ms）给一次宽恕：把 Exact/Exact+ 降为 Near，不含最后一个 tick。
## 运行：godot --headless --path <项目> --script res://tests/test_hold_judge.gd

const SHORT := {"Exact+": "E", "Exact": "X", "Near": "N", "Break": "B", "": "-"}

var _failures := 0
var _cases := 0


func _initialize() -> void:
	# 1) 全程按住：头正好命中，tick 全 Exact+
	_case("全程按住", 10.0, 12.0, 0.5, [[9.98, true]], [9.98], "Exact+", "EEEE")

	# 2) 从未按下：头 Break，tick 全 Break
	_case("从未按下", 10.0, 12.0, 0.5, [], [], "Break", "BBBB")

	# 3) 头判按太早（130ms，落在 100…150ms）：记 Break，但手里的长按照常
	_case("头判太早 130ms", 10.0, 12.0, 0.5, [[9.87, true]], [9.87], "Break", "EEEE")

	# 4) 头判太晚（+200ms）：窗口内没按下 -> Break；随后按住，tick 照常
	#    注意：头判没按上 -> 音符已经开始了却没有手指在它上面，
	#    "提前松手宽恕"会作用于第一个落定的 tick（Exact+ 降为 Near）
	_case("头判太晚 200ms", 10.0, 12.0, 0.5, [[10.2, true]], [10.2], "Break", "NEEE")

	# 5) 提前松手（tick 前 150ms）并保持松开：松手超过了 100ms 的宽限，
	#    从该 tick 起全部 Break（宽恕只能把 Exact/Exact+ 降成 Near，
	#    救不回已经退化成 Break 的判定点）
	_case("松手 150ms 后保持松开", 10.0, 12.0, 0.5,
		[[9.98, true], [10.35, false]], [9.98], "Exact+", "BBBB")

	# 6) 松手 50ms 内又按回来：档位随"最近事件时刻"折算成 Exact（Perfect），
	#    但提前松手宽恕会把这一次降成 Near
	_case("松手 50ms 后按回", 10.0, 12.0, 0.5,
		[[9.98, true], [10.45, false], [10.52, true]], [9.98], "Exact+", "NEEE")

	# 7) 最后一个 tick 不受宽恕：结束前 50ms 松手 -> Exact
	_case("末尾 50ms 松手", 10.0, 12.0, 0.5,
		[[9.98, true], [11.95, false]], [9.98], "Exact+", "EEEX")

	# 8) 多轨长按：0..2 轨内任意一条按住即可 —— 只按住第 1 轨也照样 Exact+
	_case("多轨按住第 1 轨", 10.0, 12.0, 0.5, [[], [[9.98, true]], []], [9.98],
		"Exact+", "EEEE", 0, 2, true)

	# 9) 按住范围之外的第 3 轨：不算保持 -> 头 Break、tick 全 Break
	_case("范围外按住不算", 10.0, 12.0, 0.5, [[], [], [], [[9.98, true]]], [],
		"Break", "BBBB", 0, 2, true)

	# 10) 判定点数量：不足半拍的长按只有"起点 + 末尾"两个
	_case("不足半拍（0.3s）", 10.0, 10.3, 0.5, [[9.98, true]], [9.98], "Exact+", "E")

	# 11) 超短长按：`<2ms` 只有"开头点击"一个判定点（对比空域是 0 个）；
	#     `2ms…半拍` 是"开头 + 末尾"两个判定点
	_case("超短长按（1ms）·按下", 10.0, 10.001, 0.25, [[10.0, true]], [10.0], "Exact+", "")
	_case("超短长按（1ms）·没按", 10.0, 10.001, 0.25, [], [], "Break", "")
	_case("超短长按（8ms）·按住", 10.0, 10.008, 0.25, [[9.99, true]], [9.99], "Exact+", "E")
	_case("超短长按（8ms）·没按", 10.0, 10.008, 0.25, [], [], "Break", "B")

	# 12) 超短长按 + 粗帧步长（40ms 一帧，没有任何一帧落在音符区间里）：
	#     判定用的是"按下/抬起事件时刻"与"按住时的最近帧"，照样判得准
	_frame_case("超短长按（8ms）·按住·40ms 帧步长", 10.0, 10.008,
		[[9.99, true]], [9.99], "Exact+", "E")
	_frame_case("超短长按（8ms）·没按·40ms 帧步长", 10.0, 10.008,
		[], [], "Break", "B")

	# 13) 卡顿跳帧：一帧之内跨过整段时，每个判定点都必须在同一次 step 里落地
	#     （跳帧会让按住中的 tick 也拿不到 Shiny —— 原版同样按"现在"评估，没有补判）
	_jump_case("一帧跨过整段（按住）", 10.0, 12.0, 0.5, [[9.98, true]], [9.98], "Exact+", "")
	_jump_case("一帧跨过整段（没按）", 10.0, 12.0, 0.5, [], [], "Break", "BBBB")

	print("== 用例 %d 个，失败 %d 个 ==" % [_cases, _failures])
	quit(1 if _failures > 0 else 0)


## 判定点：半拍网格 + 末尾补点（与 GameMain.judgement_ticks 同规则，这里独立算一遍）
func _ticks(head: float, tail: float, tick: float) -> Array:
	var out: Array = []
	var offset := 0.0
	while tail - head + 1e-9 >= offset + tick:
		offset += tick
		out.append(head + offset)
	if tail - head - offset >= 0.002 - 1e-9:
		out.append(tail)
	return out


## events：单轨用 [[时刻, 按下], ...]；per_lane = true 时用"每个轨道一条"的数组
func _lanes(events: Array, from_lane: int, to_lane: int, per_lane: bool = false) -> HoldLaneState:
	var all: Array = []
	for lane in range(6):
		var rows: Array = events
		if per_lane:
			rows = events[lane] if lane < events.size() else []
		var timeline := StateTimeline.new()
		for ev in rows:
			timeline.record(float(ev[0]), bool(ev[1]))
		all.append(timeline)
	var state := HoldLaneState.new()
	state.setup(all, from_lane, to_lane)
	return state


func _drive(judge: HoldJudge, lanes: HoldLaneState, head: float, tail: float,
		presses: Array, frame_step: float, tail_pad: float) -> void:
	var now := head - 0.35
	var press_index := 0
	while now < tail + tail_pad:
		while press_index < presses.size() and float(presses[press_index]) <= now + 1e-9:
			judge.on_press(float(presses[press_index]))
			press_index += 1
		# 与 HoldNote 每帧做法一致：音符已开始、范围内没人按住、还剩 >50ms -> 标记宽恕
		if now >= head and not lanes.any_held(now) and (tail - now) * 1000.0 > 50.0:
			judge.mark_early_release()
		judge.step(now, lanes)
		now += frame_step
	judge.finish(tail + tail_pad, lanes)


func _text(judge: HoldJudge) -> String:
	var parts := PackedStringArray()
	for v in judge.verdicts:
		parts.append(SHORT.get(str(v), "?"))
	return "".join(parts)


func _case(title: String, head: float, tail: float, tick: float, events: Array,
		presses: Array, expected_head: String, expected: String,
		from_lane: int = 1, to_lane: int = 1, per_lane: bool = false) -> void:
	_cases += 1
	var lanes := _lanes(events, from_lane, to_lane, per_lane)
	var judge := HoldJudge.new()
	judge.setup(_ticks(head, tail, tick), head)
	_drive(judge, lanes, head, tail, presses, 0.001, 0.35)
	_check(title, judge, expected_head, expected)


func _jump_case(title: String, head: float, tail: float, tick: float, events: Array,
		presses: Array, expected_head: String, expected: String) -> void:
	_cases += 1
	var lanes := _lanes(events, 1, 1)
	var judge := HoldJudge.new()
	judge.setup(_ticks(head, tail, tick), head)
	_drive(judge, lanes, head, tail, presses, 0.7, 0.7)
	_check(title, judge, expected_head, expected)


## 自定义帧步长（模拟低帧率 / 卡顿）
func _frame_case(title: String, head: float, tail: float, events: Array,
		presses: Array, expected_head: String, expected: String) -> void:
	_cases += 1
	var lanes := _lanes(events, 1, 1)
	var judge := HoldJudge.new()
	judge.setup(_ticks(head, tail, 0.25), head)
	_drive(judge, lanes, head, tail, presses, 0.04, 0.4)
	_check(title, judge, expected_head, expected)


func _check(title: String, judge: HoldJudge, expected_head: String, expected: String) -> void:
	var got := _text(judge)
	var problems := PackedStringArray()
	if judge.head_verdict != expected_head:
		problems.append("开头期望 %s 实际 %s" % [expected_head, judge.head_verdict])
	if not expected.is_empty() and got != expected:
		problems.append("tick 期望 %s 实际 %s" % [expected, got])
	if judge.judged_count != judge.ticks.size():
		problems.append("还有 %d 个 tick 没落地" % (judge.ticks.size() - judge.judged_count))
	if problems.is_empty():
		print("  [OK]   %s -> 头=%s tick=%s" % [title, judge.head_verdict, got])
	else:
		_failures += 1
		print("  [FAIL] %s\n         %s" % [title, "；".join(problems)])
