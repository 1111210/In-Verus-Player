extends SceneTree

## 滑键判定自测（窗口 ×2、无"滑太早"惩罚、吸附最优、随时可升级）。
## 运行：godot --headless --path <项目> --script res://tests/test_slide_judge.gd

var _failures := 0
var _cases := 0


func _initialize() -> void:
	# 正中滑 -> Exact+ 立即结算，不等待
	_case("正中滑动", 10.0, [10.0], "Exact+", 10.0)
	# 太早 60ms -> Exact；等到"Exact+ 末刻"仍没有更好的 -> 结算 Exact
	_case("太早60ms等到Exact+末刻", 10.0, [9.94], "Exact", 10.05)
	# 太早 60ms 后补一次 Exact+
	_case("太早60ms后补Exact+", 10.0, [9.94, 10.03], "Exact+", 10.03)
	# 太早 150ms -> Near；等到"Exact 末刻" -> 结算 Near
	_case("太早150ms等到Exact末刻", 10.0, [9.85], "Near", 10.10)
	# 太早 150ms 后补一次 Exact（此时 Exact+ 已来不及）-> 立即 Exact
	_case("太早150ms后补Exact", 10.0, [9.85, 10.06], "Exact", 10.06)
	# 太晚 150ms -> 更好的档位（Exact）已经过期 -> 立即 Near
	_case("太晚150ms立即Near", 10.0, [10.15], "Near", 10.15)
	# 太晚 400ms -> Break（只有太晚才有 Break）
	_case("太晚400ms立即Break", 10.0, [10.40], "Break", 10.40)
	# 一直没滑 -> 时限到判 Break
	_case("一直没滑", 10.0, [], "Break", 10.60)
	# 太早 400ms：早于 Near 窗口 -> 直接忽略（没有"滑太早"的惩罚），随后正中
	_case("太早400ms被忽略", 10.0, [9.60, 10.0], "Exact+", 10.0)
	# 连续升级：Near -> Exact -> Exact+（最后一步立即结算）
	_case("连续升级到Exact+", 10.0, [9.80, 9.92, 10.00], "Exact+", 10.00)

	# 方向：反向滑动不成立（零位移也不算）
	_check_direction("右滑匹配右向滑键", 1.0, 1, true)
	_check_direction("左滑不匹配右向滑键", -1.0, 1, false)
	_check_direction("左滑匹配左向滑键", -1.0, -1, true)
	_check_direction("零位移不算滑动", 0.0, 1, false)

	print("== 用例 %d 个，失败 %d 个 ==" % [_cases, _failures])
	quit(1 if _failures > 0 else 0)


func _check_direction(title: String, move_dx: float, slide_direction: int, expected: bool) -> void:
	_cases += 1
	var got := SlideJudge.direction_matches(move_dx, slide_direction)
	if got == expected:
		print("  [OK]   %s -> %s" % [title, str(got)])
	else:
		_failures += 1
		print("  [FAIL] %s\n         期望 %s 实际 %s" % [title, str(expected), str(got)])


func _case(title: String, target: float, swipes: Array, expected: String, expected_time: float) -> void:
	_cases += 1
	var judge := SlideJudge.new()
	judge.setup(target)
	var times: Array = swipes.duplicate()
	times.sort()
	var next_swipe := 0
	var result := ""
	var result_time := 0.0
	var now := target - 1.0
	while now <= target + 1.0:
		# 先登记本帧发生的滑动，再轮询等待是否结束（与游戏里的调用顺序一致）
		while next_swipe < times.size() and float(times[next_swipe]) <= now + 1e-9:
			var verdict := judge.register_swipe(float(times[next_swipe]))
			if verdict != "":
				result = verdict
				result_time = float(times[next_swipe])
			next_swipe += 1
			if result != "":
				break
		if result == "":
			var polled := judge.poll(now)
			if polled != "":
				result = polled
				result_time = now
		if result != "":
			break
		now += 0.001

	var problems := PackedStringArray()
	if result != expected:
		problems.append("期望 %s 实际 %s" % [expected, result])
	elif absf(result_time - expected_time) > 0.003:
		problems.append("结算时刻期望 %.3f 实际 %.3f" % [expected_time, result_time])
	if problems.is_empty():
		print("  [OK]   %s -> %s @ %.3f" % [title, result, result_time])
	else:
		_failures += 1
		print("  [FAIL] %s\n         %s" % [title, "；".join(problems)])
