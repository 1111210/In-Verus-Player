class_name SlideJudge
extends RefCounted

## 滑键（原版 Flick）判定器 —— 与原版 InFalsus 一致（`_E._VD._nz`，方法 #27922）。
##
## 规则（阶梯 B + 掩码棘轮，见 JudgeTier）：
##  * 窗口是单键的 2 倍：Exact+ ±50ms、Exact ±100ms、Near ±200ms；
##    晚于 200ms 判 Break，早于 200ms 之外不判（也不惩罚）；
##  * 每帧重算档位，写入受棘轮掩码约束 → 只记窗口里**出现过的最优档位**；
##  * 但只有"手势在位"的那一帧才把档位吸进来：
##    手指落在滑键横向范围内（本类的调用方负责）且滑动方向与谱面一致；
##  * 音符还没到点（dt ≥ 0）永不消耗，继续吸附；过点后
##      - 已经是 Exact+ → 立即锁定；
##      - 不可能再升档 → 按已吸附到的最优档位落地；
##  * 整段窗口里都没有手势在位 → Break。
##
## 证据见 `_extract/out/docs/06_音游判定机制分析.md` §5.3、§9.4、§12.6。

var target_time: float = 0.0
## 当前吸附到的最优档位（JudgeTier.*）
var tier: int = JudgeTier.NONE
var finalized: bool = false


func setup(slide_target_time: float) -> void:
	target_time = slide_target_time
	tier = JudgeTier.NONE
	finalized = false


## 滑动方向是否与谱面一致（零位移不算滑动）
static func direction_matches(move_dx: float, slide_direction: int) -> bool:
	if absf(move_dx) < 1e-9:
		return false
	return signf(move_dx) == signf(float(slide_direction))


## 登记一次"手势在位"的滑动（方向正确、且落在滑键横向范围内）。
## 返回非空字符串表示本帧就结算。
func register_swipe(now: float) -> String:
	return _update(now, true)


## 每帧轮询：没有手势时也要推进（拖过 200ms 会退化成 Break）
func poll(now: float) -> String:
	return _update(now, false)


func _finish() -> String:
	finalized = true
	return JudgeTier.bucket(tier if tier != JudgeTier.NONE else JudgeTier.MISS)


## 自动播放直接判 Exact+：锁定档位并返回结果，调用方不再直接改判定器状态。
func mark_exact() -> String:
	tier = JudgeTier.SHINY
	finalized = true
	return JudgeTier.bucket(JudgeTier.SHINY)


## 原版 `_nz` 的逐帧判定
func _update(now: float, force: bool) -> String:
	if finalized:
		return ""
	var dt_ms := (target_time - now) * 1000.0
	if dt_ms > JudgeTier.B_EARLY_IGNORE + 1e-9:
		return ""                                  # 音符还没进入窗口
	var observed := JudgeTier.flick_ladder(dt_ms)
	var mask: int = JudgeTier.MASK_LATE if dt_ms < 0.0 else JudgeTier.MASK_EARLY
	var allowed := JudgeTier.can_write(mask, observed, tier)
	# 只有手势在位、或这一帧已经掉到 Break 才会写档
	if allowed and (force or observed == JudgeTier.MISS):
		tier = observed
	if dt_ms >= 0.0:
		return ""                                  # 音符还没过点：永不消耗
	if not allowed:
		return _finish()                           # 晚且升不上去：按已吸附的档位落地
	if tier == JudgeTier.SHINY:
		return _finish()                           # 已经吸到最优，过点即锁定
	return ""
