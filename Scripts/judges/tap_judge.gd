class_name TapJudge
extends RefCounted

## 单键 / 多轨按键的判定器。
##
## 职责边界：主程序负责"把一次键盘按下派发给范围内最近的、还没判定过的单键或长按开头"
## （见 GameMain._dispatch_presses），本类只回答两件事 ——
##   * 这次按下还在不在可命中的窗口内（in_window）；
##   * 落在哪一档（verdict_for）。
## 判定只与"按下时刻 vs 判定时刻"的差有关，与物件在画面上的位置无关。

## 判定窗口（秒）：|误差| ≤ 对应值即该档位
const W_EXACT_PLUS := 0.025
const W_EXACT := 0.050
const W_NEAR := 0.125
## 可被按键消费的最大误差：再远就不该派发过来（否则会白吃一个物件）
const WINDOW := 0.300

var target_time: float = 0.0


func setup(judge_time: float) -> void:
	target_time = judge_time


## 这次按下（误差 = 判定时刻 − 按下时刻）是否还在窗口内
static func in_window(diff: float) -> bool:
	return absf(diff) < WINDOW


## 按下时刻 -> 档位；调用前必须确认 in_window()
func verdict_for(press_time: float) -> String:
	var magnitude := absf(target_time - press_time)
	if magnitude <= W_EXACT_PLUS:
		return "Exact+"
	if magnitude <= W_EXACT:
		return "Exact"
	if magnitude <= W_NEAR:
		return "Near"
	return "Break"


## 本物件贡献的判定数量（单键 / 多轨按键都是 1 个）
func judgement_point_count() -> int:
	return 1
