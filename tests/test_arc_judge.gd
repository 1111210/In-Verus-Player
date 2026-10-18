extends SceneTree

## 空域判定自测（ArcJudge + SkyChain）—— 每个物件**独立**的连崩状态机，由手指位置驱动：
##  * 判定点铺在半拍（T = 60000/BPM × 0.5 ms）网格上，末尾离最后一个网格点 ≥2ms 才补一点；
##    每个判定点只有 Exact+ / Break 两档；
##  * 手指在判定带内 -> 安全时长按 1 倍速回到上限；
##    手指离开判定带 -> 按 2 倍速消耗（300ms 的安全时长 ≈ 150ms 宽限）；
##  * 安全时长耗尽 -> 断连 + 500ms 强制 Miss 期，期内到期的判定点一律 Break；
##  * 强制期结束回到带内 -> 重新成活，挂起的判定点恢复 Exact+；
##  * 音符结束时仍未成活 -> 挂起的判定点一次性全部 Break。
## 禁区与空域共用本判定机（保持状态取反 + 判定带内缩），故不另列用例。
## 运行：godot --headless --path <项目> --script res://tests/test_arc_judge.gd

const SHORT := {"Exact+": "E", "Break": "B", "": "-"}

var _failures := 0
var _cases := 0


func _initialize() -> void:
	# 1) 全程在带内：所有判定点 Exact+
	_case("全程在带内", 10.0, 12.0, 0.5, [[9.9, true]], "EEEE")

	# 2) 离带 100ms：安全时长掉 200ms，还剩 100ms -> 不断连
	_case("离带 100ms 后回来", 10.0, 12.0, 0.5,
		[[9.9, true], [10.55, false], [10.65, true]], "EEEE")

	# 3) 离带 250ms：安全时长在离带 150ms 处耗尽 -> 断连 + 强制 Miss 到 10.70
	#    10.5 的判定点落在强制期内 -> Break；10.30 回到带内后重新成活，后面恢复 Exact+
	_case("离带 250ms（断连一次）", 10.0, 12.0, 0.5,
		[[9.9, true], [10.05, false], [10.3, true]], "BEEE")

	# 4) 从头到尾都在带外：断连 -> 强制期 -> 再断连……全部判定点 Break
	_case("全程在带外", 10.0, 12.0, 0.5, [], "BBBB")

	# 5) 一开始在带外、中途才进带：断连发生在进带之前，
	#    强制期（10.15–10.65）内的判定点 Break，之后恢复 Exact+
	_case("中途才进带", 10.0, 12.0, 0.5, [[10.66, true]], "BEEE")

	# 6) 强制期刚结束还没进带 -> 判定点先挂起（pending），
	#    随后回到带内时恢复成 Exact+
	_case("强制期结束仍在外、随后进带", 10.0, 11.0, 0.5,
		[[9.9, true], [10.0, false], [10.66, true]], "EE", [10.65, 11.0])

	# 7) 音符结束时仍未成活 -> 挂着的判定点一次性全部 Break
	_case("结束仍未成活", 10.0, 10.7, 0.5, [], "BB")

	# 8) 判定点生成：不足半拍只有末尾点；恰好半拍只有网格点
	_case("不足半拍", 10.0, 10.15, 0.25, [[9.9, true]], "E")
	_case("恰好半拍", 10.0, 10.25, 0.25, [[9.9, true]], "E")

	# 9) 超短空域（比一帧还短）：原版 `_pb` 只补"末尾判定点"，且时长 <2ms 时一个点都不建
	#    这里用 8ms（1 个判定点）+ 40ms 的粗帧步长，没有任何一帧落在音符区间内：
	#     * 手指在这段窗口里在带内 -> 照样 Exact+（成活判定走时间线，不看帧）
	#     * 手指完全没接触     -> Break（且长度不足以把 300ms 安全时长耗光，不会连崩）
	_short_case("超短空域·碰到过", 10.0, 10.008, [[9.9, true], [10.02, false]], "E")
	_short_case("超短空域·没碰到", 10.0, 10.008, [], "B")

	# 10) 卡顿跳帧：一帧跨过整段时每个判定点都要落地
	_jump_case("一帧跨过整段（在带内）", 10.0, 12.0, 0.5, [[9.9, true]], "EEEE")
	_jump_case("一帧跨过整段（全程在带外）", 10.0, 12.0, 0.5, [], "BBBB")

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


func _run(head: float, tail: float, tick: float, events: Array, ticks_override: Array,
		frame: float) -> ArcJudge:
	var ticks: Array = ticks_override if not ticks_override.is_empty() else _ticks(head, tail, tick)
	var history := StateTimeline.new()
	for ev in events:
		history.record(float(ev[0]), bool(ev[1]))
	var judge := ArcJudge.new()
	judge.setup(ticks, head, tail, [[head, -1.0, 1.0, "linear"], [tail, -1.0, 1.0, "linear"]],
		0.14, 1.0)
	var now := head - 0.35
	while now < tail + 0.35:
		judge.step(now, history)
		now += frame
	judge.finish(tail + 0.35, history)
	return judge


## 用"比音符还长的帧步长"跑，模拟低帧率 / 卡顿下超短空域的情形
func _short_case(title: String, head: float, tail: float, events: Array, expected: String) -> void:
	_cases += 1
	var judge := _run(head, tail, 0.25, events, [], 0.04)
	var got := _text(judge)
	if got == expected and judge.judged_count == judge.ticks.size():
		print("  [OK]   %s -> %s（%d 个判定点）" % [title, got, judge.ticks.size()])
	else:
		_failures += 1
		print("  [FAIL] %s\n         期望 %s 实际 %s（判定点数 %d）"
			% [title, expected, got, judge.ticks.size()])


func _text(judge: ArcJudge) -> String:
	var parts := PackedStringArray()
	for v in judge.verdicts:
		parts.append(SHORT.get(str(v), "?"))
	return "".join(parts)


func _case(title: String, head: float, tail: float, tick: float, events: Array,
		expected: String, ticks_override: Array = []) -> void:
	_cases += 1
	var judge := _run(head, tail, tick, events, ticks_override, 0.001)
	var got := _text(judge)
	if got == expected and judge.judged_count == judge.ticks.size():
		print("  [OK]   %s -> %s" % [title, got])
	else:
		_failures += 1
		print("  [FAIL] %s\n         期望 %s（%d 个）实际 %s（%d 个）"
			% [title, expected, judge.ticks.size(), got, judge.judged_count])


## 一帧之内跨过整段（模拟卡顿跳帧）：每个判定点都必须落地
func _jump_case(title: String, head: float, tail: float, tick: float, events: Array,
		expected: String) -> void:
	_cases += 1
	var judge := _run(head, tail, tick, events, [], 0.7)
	var got := _text(judge)
	if got == expected and judge.judged_count == judge.ticks.size():
		print("  [OK]   %s -> %s（%d 个判定点全部落地）" % [title, got, judge.judged_count])
	else:
		_failures += 1
		print("  [FAIL] %s\n         期望 %s（%d 个）实际 %s（%d 个）"
			% [title, expected, judge.ticks.size(), got, judge.judged_count])
