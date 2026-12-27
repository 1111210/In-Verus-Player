class_name TapJudge
extends RefCounted

const TIME_UNITS = preload("res://Scripts/time_units.gd")

## 单键 / 多轨按键的判定器 —— 窗口与原版 InFalsus 一致（阶梯 A，见 JudgeTier）。
##
## 职责边界与原版一致：主程序负责把一次"键盘按下事件"派发给范围内最近的、
## 还没判定的单键或长按开头（原版 `_VD._Oz` 的候选槽派发），
## 本类只回答这次按下落在哪一档。
##
## 原版 `_pz` PATH_B 的时间边界：
##  * |dt| ≤ 25 / 50 / 100 ms → Exact+ / Exact / Near；
##  * dt < −100 ms（按太晚）→ Break；
##  * dt > +150 ms（按太早）→ 不派发，判定点留给后面的输入；
##  * 100 ms < dt ≤ 150 ms 且确实按在该轨道上 → Break（太早惩罚，见 JudgeTier.tap_press_tier）。

## 可派发的最大提前量 / 最大延迟（秒），由阶梯 A 的毫秒边界换算。
const EARLY_LIMIT := JudgeTier.A_EARLY_IGNORE / 1000.0
const LATE_LIMIT := -JudgeTier.A_LATE_IGNORE / 1000.0

var target_time: float = 0.0


func setup(judge_time: float) -> void:
	target_time = judge_time


## 这次按下是否落在可派发范围内（diff = 音符时间 − 按下时间，正 = 早）
static func in_press_window(diff: float) -> bool:
	return diff >= -LATE_LIMIT - TIME_UNITS.EPS_SEC and diff <= EARLY_LIMIT + TIME_UNITS.EPS_SEC


## 按下时刻 -> 档位（只应在 in_press_window() 通过后调用）
func verdict_for(press_time: float) -> String:
	return JudgeTier.bucket(JudgeTier.tap_press_tier((target_time - press_time) * 1000.0))


## 判定点是否已经超过可命中的最晚时刻；超过之后只有太晚才自动判 Miss。
func has_expired(now: float) -> bool:
	return now > target_time + LATE_LIMIT


## 本物件贡献的判定数量
func judgement_point_count() -> int:
	return 1
