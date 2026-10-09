extends SceneTree

## 区间判定自测：地面长按（开头点击 + 每半拍一个区间）、空域（同一套机制但
## "保持"= 鼠标在区域内、无开头判定）、禁区（与空域完全一致，只是"保持"取反）。
## 运行：godot --headless --path <项目> --script res://tests/test_interval_judge.gd

const SHORT := {"Exact+": "E", "Exact": "X", "Near": "N", "Break": "B", "": "-"}

var _failures := 0
var _cases := 0


func _initialize() -> void:
	# ---------------------------------------------------------------- 长按
	# 1) 标准按住：头正好命中，主体全 Exact+
	_case("全程按住", 10.0, 12.0, 0.5, [[9.98, true]], "Exact+", ["E", "E", "E", "E"])

	# 2) 区间内松手但区间结束时已按回 -> 该区间 Near
	_case("区间内松手、结束时按下", 10.0, 12.0, 0.5,
		[[9.98, true], [10.1, false], [10.3, true]], "Exact+", ["N", "E", "E", "E"])

	# 3) 松手跨区间边界、150ms 内按回 -> 延后区间 Near，后续照常
	_case("松手跨区间+150ms内按回", 10.0, 12.0, 0.5,
		[[9.98, true], [10.45, false], [10.55, true]], "Exact+", ["N", "E", "E", "E"])

	# 4) 松手达到 200ms -> 该延后区间 Break；之后重新按住仍可 Exact+
	_case("松手达200ms", 10.0, 12.0, 0.5,
		[[9.98, true], [10.1, false], [10.6, true]], "Exact+", ["B", "E", "E", "E"])

	# 5) 全程没有按下 -> 开头 Break，区间全 Break
	_case("从未按下", 10.0, 12.0, 0.5, [], "Break", ["B", "B", "B", "B"])

	# 6) 同一区间内多次松开按下：只算最后一次松手，区间判 Near（不累积）
	_case("区间内多次松按", 10.0, 12.0, 0.5,
		[[9.98, true], [10.05, false], [10.10, true], [10.15, false], [10.20, true]],
		"Exact+", ["N", "E", "E", "E"])

	# 7) 两个延后区间 + 200ms 内按回 -> **第一个**延后区间 Near，其余 Break
	#    （半拍比 200ms 短时才可能同时攒下两个，这里用 0.08s 的合成区间）
	_case("两个延后区间（第一个 Near）", 10.0, 10.24, 0.08,
		[[9.98, true], [10.05, false], [10.21, true]], "Exact+", ["N", "B", "E"])

	# 8) 中途松手后一直不按 -> 松手所在区间及之后都 Break
	_case("中途松手不再按", 10.0, 12.0, 0.5,
		[[9.98, true], [10.6, false]], "Exact+", ["E", "B", "B", "B"])

	# 9) 开头按太早（-200ms，Break）：第一个判定区间提前到按下时刻开始
	_case("开头太早->首区间提前", 10.0, 12.0, 0.5,
		[[9.8, true]], "Break", ["E", "E", "E", "E"], true)

	# 10) 开头按太晚（+200ms，Break）：第一个判定区间不延迟开始
	_case("开头太晚->首区间不延迟", 10.0, 12.0, 0.5,
		[[10.2, true]], "Break", ["E", "E", "E", "E"], false)

	# 11) 长按结束：延后区间按"当前松手时长"立即收尾（此处 100ms -> Near）
	_case("结束时按当前松手时长收尾", 10.0, 12.0, 0.5,
		[[9.98, true], [11.9, false]], "Exact+", ["E", "E", "E", "N"])

	# 12) 窗口（±300ms）之外按下并一直按住 -> 开头不算命中（Break），但主体区间照常
	_case("窗口外按住不算开头命中", 10.0, 12.0, 0.5,
		[[9.0, true]], "Break", ["E", "E", "E", "E"])

	# 13) 持续时间不足 300ms 且玩家没按：物件在窗口走完之前就被回收，
	#     开头点击也必须给个判定（Break）—— 否则这个判定点会凭空消失，
	#     实际判定数量就和打分用的"总判定点"对不上。
	#     （区间本身按延后规则收尾：松手时长 0.1s < 200ms → 第一个延后区间判 Near）
	_case("短于300ms且没按->开头仍要结算", 10.0, 10.1, 0.1, [], "Break", ["N"])

	# 14) 同样短，但玩家在"窗口内、长按结束前"确实按下了：
	#     开头必须照常按误差给档（强制结算只负责没按的情况，不能覆盖它）
	#     （这里按下时刻 10.02 = +20ms，落在 Exact+ 的 ±25ms 内，所以是 Exact+）
	_case("短于300ms但在结束前按下", 10.0, 10.1, 0.1,
		[[10.02, true]], "Exact+", ["E"])

	# 15) 开头点击的档位：|误差| ≤25ms -> Exact+，≤50ms -> Exact，
	#     ≤125ms -> Near，>125ms（仍在 ±300ms 窗口内）-> Break。
	#     正负两侧各测一个，且刻意避开刚好等于边界的浮点值。
	_case("头 +20ms -> Exact+", 10.0, 12.0, 0.5,
		[[10.02, true]], "Exact+", ["E", "E", "E", "E"], false)
	_case("头 -20ms -> Exact+", 10.0, 12.0, 0.5,
		[[9.98, true]], "Exact+", ["E", "E", "E", "E"], true)
	_case("头 +40ms -> Exact", 10.0, 12.0, 0.5,
		[[10.04, true]], "Exact", ["E", "E", "E", "E"], false)
	_case("头 -40ms -> Exact", 10.0, 12.0, 0.5,
		[[9.96, true]], "Exact", ["E", "E", "E", "E"], true)
	_case("头 +100ms -> Near", 10.0, 12.0, 0.5,
		[[10.1, true]], "Near", ["E", "E", "E", "E"], false)
	_case("头 -100ms -> Near", 10.0, 12.0, 0.5,
		[[9.9, true]], "Near", ["E", "E", "E", "E"], true)
	_case("头 +200ms -> Break", 10.0, 12.0, 0.5,
		[[10.2, true]], "Break", ["E", "E", "E", "E"], false)
	_case("头 -200ms -> Break", 10.0, 12.0, 0.5,
		[[9.8, true]], "Break", ["E", "E", "E", "E"], true)

	# ---------------------------------------------------------------- 空域
	# 状态含义："保持" = 鼠标停在区域内
	_case("空域·全程停在区域内", 10.0, 12.0, 0.5,
		[[9.9, true]], "", ["E", "E", "E", "E"], null, false)
	_case("空域·离开100ms后回来", 10.0, 12.0, 0.5,
		[[9.9, true], [10.45, false], [10.55, true]], "", ["N", "E", "E", "E"], null, false)
	_case("空域·离开超过200ms", 10.0, 12.0, 0.5,
		[[9.9, true], [10.1, false], [10.6, true]], "", ["B", "E", "E", "E"], null, false)
	_case("空域·从未进入区域", 10.0, 12.0, 0.5,
		[], "", ["B", "B", "B", "B"], null, false)

	# ---------------------------------------------------------------- 禁区
	# 规则与空域一致，只是"保持"取反 = 鼠标必须待在区域外。
	# 下面喂给判定机的仍然是"保持/安全"时间线（取反由 ForbiddenNote 负责）。
	_case("禁区·全程待在区域外", 10.0, 12.0, 0.5,
		[[9.9, true]], "", ["E", "E", "E", "E"], null, false)
	_case("禁区·短暂闯入又退出（100ms）", 10.0, 12.0, 0.5,
		[[9.9, true], [10.45, false], [10.55, true]], "", ["N", "E", "E", "E"], null, false)
	_case("禁区·停在区域内超过200ms", 10.0, 12.0, 0.5,
		[[9.9, true], [10.1, false], [10.6, true]], "", ["B", "E", "E", "E"], null, false)
	_case("禁区·全程停在区域内", 10.0, 12.0, 0.5,
		[[9.9, false]], "", ["B", "B", "B", "B"], null, false)

	print("== 用例 %d 个，失败 %d 个 ==" % [_cases, _failures])
	quit(1 if _failures > 0 else 0)


func _case(title: String, head: float, tail: float, step: float, events: Array,
		expected_head: String, expected: Array, expect_shift: Variant = null,
		with_head: bool = true) -> void:
	_cases += 1
	var intervals: Array = []
	var t := head
	while t < tail - 1e-9:
		var next_t: float = minf(t + step, tail)
		intervals.append([t, next_t])
		t = next_t
	var history := StateTimeline.new()
	for ev in events:
		history.record(float(ev[0]), bool(ev[1]))
	var judge := IntervalJudge.new()
	judge.setup(intervals, head, with_head)
	# 推进到尾部之前（区间按拍网格判定）；到尾部再调用 finish 收尾
	var now := head - 0.35
	while now < tail - 1e-9:
		judge.step(now, history)
		now += 0.001
	judge.finish(tail, history)

	var problems := PackedStringArray()
	if with_head and judge.head_verdict != expected_head:
		problems.append("开头期望 %s 实际 %s" % [expected_head, judge.head_verdict])
	var got := PackedStringArray()
	for v in judge.verdicts:
		got.append(SHORT.get(str(v), "?"))
	var want := PackedStringArray()
	for v in expected:
		want.append(str(v))
	if got != want:
		problems.append("区间期望 %s 实际 %s" % [str(want), str(got)])
	if expect_shift != null and judge.head_shifted != bool(expect_shift):
		problems.append("首区间提前=%s 期望 %s" % [str(judge.head_shifted), str(expect_shift)])

	if problems.is_empty():
		print("  [OK]   %s -> 头=%s 区间=%s" % [title, judge.head_verdict, str(got)])
	else:
		_failures += 1
		print("  [FAIL] %s\n         %s" % [title, "；".join(problems)])
