extends SceneTree

## 播放器物件的叠放顺序：
##  * 主图层与轨道跨度由材质 render_priority 决定；
##  * 同轨道跨度的长按持续时间由 y 深度偏移决定。
## 运行：godot --headless --path <项目> --script res://tests/test_draw_order.gd

const ORDER := preload("res://Scripts/draw_order.gd")
const GAME_SCRIPT := preload("res://Scripts/game_main.gd")

var failures := 0
var cases := 0


func check(title: String, ok: bool, detail: String = "") -> void:
	cases += 1
	if ok:
		print("  [OK]   %s" % title)
	else:
		failures += 1
		print("  [FAIL] %s%s" % [title, "" if detail.is_empty() else "；" + detail])


func _init() -> void:
	var game = GAME_SCRIPT.new()
	var mh_wide := game.layer_priority(game.LAYER_MULTI_HOLD, 6)
	var mh_narrow := game.layer_priority(game.LAYER_MULTI_HOLD, 2)
	var sh := game.layer_priority(game.LAYER_SINGLE_HOLD, 1)
	var mt_wide := game.layer_priority(game.LAYER_MULTI_TAP, 6)
	var st := game.layer_priority(game.LAYER_SINGLE_TAP, 1)
	check("主图层与多轨跨度自下而上", mh_wide < mh_narrow and mh_narrow < sh
		and sh < mt_wide and mt_wide < st,
		"%d %d %d %d %d" % [mh_wide, mh_narrow, sh, mt_wide, st])

	var chart := {
		"holds": [
			[0.0, 0, 1, 8.0, 0],
			[4.0, 0, 1, 2.0, 0],
			[8.0, 0, 1, 4.0, 0],
			[12.0, 0, 2, 1.0, 0],
		],
	}
	var orders := ORDER.build_hold_duration_orders(chart["holds"])
	var longest: Vector2i = orders[0]
	var shortest: Vector2i = orders[1]
	check("同跨度持续时间名次：长按在下", longest.x == 0 and shortest.x == 2,
		"%s %s" % [longest, shortest])
	check("短长按获得更高的绘制偏移",
		ORDER.hold_duration_y_offset(shortest) > ORDER.hold_duration_y_offset(longest))
	check("偏移不会跨过相邻优先级",
		ORDER.DURATION_Y_RANGE < 0.0001,
		str(ORDER.DURATION_Y_RANGE))

	print("== 用例 %d 个，失败 %d 个 ==" % [cases, failures])
	game.free()
	quit(1 if failures > 0 else 0)
