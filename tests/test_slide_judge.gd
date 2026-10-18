extends SceneTree

## 滑键（原版 Flick）判定自测 —— 与原版 InFalsus 一致：
##  * 窗口是单键的 2 倍：Exact+ 50ms、Exact 100ms、Near 200ms；
##    晚于 200ms 判 Break；早于 200ms 之外直接忽略（没有"滑太早"的惩罚）；
##  * 音符过点前永不消耗；档位只升不降 -> 吸附窗口内出现过的最优档位；
##  * 过点后已经吸到 Exact+ 立刻锁定；否则等"再升不上去"时按已吸附值落地；
##  * 整段窗口里都没有手势在位 -> Break。
## 运行：godot --headless --path <项目> --script res://tests/test_slide_judge.gd

var _failures := 0
var _cases := 0


func _initialize() -> void:
	# 正中滑动：过点后立刻锁定（音符没过点前不消耗）
	_case("正中滑动", 10.0, [10.0], "Exact+", 10.001)
	# 太早 60ms：吸到 Exact 后再没有手势 -> 过点后升不上去，按 Exact 落地
	_case("太早60ms", 10.0, [9.94], "Exact", 10.101)
	# 太早 60ms 后补一次正中 -> 升到 Exact+ 并锁定
	_case("太早60ms后补正中", 10.0, [9.94, 10.0], "Exact+", 10.001)
	# 太早 120ms 后补一次正中 -> 同样升到 Exact+
	_case("太早120ms后补正中", 10.0, [9.88, 10.0], "Exact+", 10.001)
	# 太晚 150ms：吸到 Near；更好的档位已经过期 -> 立刻按 Near 落地
	_case("太晚150ms", 10.0, [10.15], "Near", 10.150)
	# 太晚 250ms：早已超过 200ms -> Break
	_case("太晚250ms", 10.0, [10.25], "Break", 10.202)
	# 一直没有滑 -> 过点 200ms 后判 Break
	_case("一直没有滑", 10.0, [], "Break", 10.202)
	# 太早 400ms：早于 200ms 窗口 -> 直接忽略（不消耗、不惩罚），随后正中照样 Exact+
	_case("太早400ms被忽略", 10.0, [9.60, 10.0], "Exact+", 10.001)
	# 连续升级：Near -> Exact -> Exact+（最后一步过点即锁定）
	_case("连续升级到Exact+", 10.0, [9.80, 9.92, 10.00], "Exact+", 10.001)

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
		# 先登记本帧发生的滑动（= 手势在位），再轮询是否该落地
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
