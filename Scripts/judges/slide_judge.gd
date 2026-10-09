class_name SlideJudge
extends RefCounted

## 滑键判定器：与单键同一套"按时间误差分档"的规则，但有三处差异：
##
## 1. 判定窗口是单键的 **2 倍**，且**没有"滑太早"的惩罚**：
##       Exact+ ±50ms，Exact ±100ms，Near ±250ms，Break ±600ms（只用于"太晚"）；
##       早于 Near 窗口（-250ms 之前）的滑动**直接忽略**，不消耗滑键、不判 Break。
## 2. 任意幅度的滑动都有效（没有最小滑动距离），而且**一次滑动可以同时命中
##    所有"滑动区间与该滑键区域相交"的滑键**（由调用方逐个派发）。
## 3. 判定吸附到最优：先滑到较低档位时**不立即结算**，而是等待"更好档位还可能出现"
##    的最后时刻，期间出现更好的档位就升级；等待结束时取期间出现的最佳档位。
##    Exact+ 无需等待，立即结算。
##
## 由此得到每个档位的等待期限（= 更好档位的最晚判定时机）：
##       Break  -> 等到 target + 250ms（Near 的末刻）
##       Near   -> 等到 target + 100ms（Exact 的末刻）
##       Exact  -> 等到 target + 50ms （Exact+ 的末刻）
##       Exact+ -> 不等待
## 如果记录档位时该时刻已经过去（例如"太晚才滑"），则立刻结算。
##
## 方向：滑动方向必须与谱面方向一致，**反向滑动一律不成立**（直接忽略，
## 不消耗滑键，也不影响后续判定）。判定由调用方在派发前用
## :func:`direction_matches` 过滤。

const W_EXACT_PLUS := 0.050
const W_EXACT := 0.100
const W_NEAR := 0.250
const W_BREAK := 0.600          # 只用于"太晚"；也用作整条滑键判 Break 的时限

const RANK := {"": -1, "Break": 0, "Near": 1, "Exact": 2, "Exact+": 3}
# 每个档位等待的"更好档位末刻"（下标 = 档位 rank）
const WAIT_WINDOW := [W_NEAR, W_EXACT, W_EXACT_PLUS, 0.0]

var target_time: float = 0.0
var best_verdict: String = ""
var finalized: bool = false

var _wait_until: float = 0.0


func setup(slide_target_time: float) -> void:
	target_time = slide_target_time
	best_verdict = ""
	finalized = false
	_wait_until = 0.0


## 滑动方向是否与谱面一致（反向、零位移都不算）
static func direction_matches(move_dx: float, slide_direction: int) -> bool:
	if absf(move_dx) < 1e-9:
		return false
	return signf(move_dx) == signf(float(slide_direction))


## 按滑动时刻给档位；太早（早于 Near 窗口）返回 ""（= 忽略这次滑动）
func verdict_for(now: float) -> String:
	var diff := now - target_time
	var magnitude := absf(diff)
	if magnitude <= W_EXACT_PLUS:
		return "Exact+"
	if magnitude <= W_EXACT:
		return "Exact"
	if magnitude <= W_NEAR:
		return "Near"
	if diff > 0.0 and magnitude <= W_BREAK:
		return "Break"           # 只有"太晚"才有 Break
	return ""


## 登记一次滑动（调用方已确认滑动区间与该滑键相交）。
## 返回非空字符串表示**本帧就要结算**（Exact+，或等待期限已过）。
func register_swipe(now: float) -> String:
	if finalized:
		return ""
	var verdict := verdict_for(now)
	if verdict == "":
		return ""                        # 太早：忽略，不惩罚
	var rank: int = RANK[verdict]
	if rank > int(RANK.get(best_verdict, -1)):
		best_verdict = verdict
		_wait_until = target_time + float(WAIT_WINDOW[rank])
	if rank >= int(RANK["Exact+"]) or now >= _wait_until:
		return _finish()                 # Exact+ 不等；更好的档位已经来不及
	return ""


## 每帧轮询：等待结束就取最佳档位；一直没滑到时限就判 Break
func poll(now: float) -> String:
	if finalized:
		return ""
	if best_verdict != "":
		if now >= _wait_until:
			return _finish()
		return ""
	if now > target_time + W_BREAK:
		best_verdict = "Break"
		return _finish()
	return ""


## 还需要等待到什么时候（用于调试/可视化）
func wait_until() -> float:
	return _wait_until


func _finish() -> String:
	finalized = true
	return best_verdict
