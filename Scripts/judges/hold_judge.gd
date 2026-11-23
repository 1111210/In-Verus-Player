class_name HoldJudge
extends RefCounted

## 地面长按的判定器 —— 与原版 InFalsus 一致（`_E._VD._pz` 的 PATH_A / PATH_B）。
##
## 判定点：开头点击 1 个 + 半拍网格上的 tick（末尾离最后一个网格点 ≥2ms 才补一点，
## 见 `GameMain.judgement_ticks()`）。
##
## 开头点击：与单键同一套阶梯（阶梯 A），由主程序把按下事件派发进来；
## 窗口内一次按下都没有 → Break。太早（100…150ms）的按下同样记 Break。
##
## 每个 tick 的档位（原版把"输入时刻"折算到轨道事件上，见 HoldLaneState）：
##   m = 覆盖轨道里最接近 tick 的候选误差（按住 → 用"现在"，松手 → 用最近事件时刻）；
##   档位 = 阶梯 A(m)；同时 raw = 阶梯 A(dt) 作为"这次输入够不够格"的判据。
##   写入受棘轮掩码约束 —— 档位只会越判越好。
##
## 落定规则：
##  * Exact+ / Break 立刻落定并消耗该 tick；
##  * Near / Exact 先挂起（pending），后续帧可以继续升档，直到"再也不可能升档"
##    才按已吸附到的最优档位落定；
##  * 松手时间超过 100ms 的 tick 会退化成 Break（原版只在"太晚"时才 Miss）；
##  * 提前松手（还剩 >50ms 就松手）给一次宽恕：把即将落定的 Exact/Exact+ 降为 Near，
##    不作用于最后一个 tick（原版 `_qEA` bit1）。
##
## 证据见 `_extract/out/docs/06_音游判定机制分析.md` §5.2、§5.7、§9.3、§12.4。

## 每个 tick 的判定时刻（秒，升序；不含开头点击）
var ticks: Array = []
## 每个 tick 已经吸附到的档位（JudgeTier.*）
var tiers: Array = []
## 与 ticks 等长："" = 还没落定
var verdicts: Array = []
var judged_count: int = 0

var head_time: float = 0.0
var end_time: float = 0.0
var head_tier: int = JudgeTier.NONE
var head_verdict: String = ""
var head_judged: bool = false

var _mercy: bool = false


func setup(tick_times: Array, start_sec: float, tail_sec: float) -> void:
	ticks = tick_times.duplicate()
	tiers = []
	tiers.resize(ticks.size())
	tiers.fill(JudgeTier.NONE)
	verdicts = []
	verdicts.resize(ticks.size())
	verdicts.fill("")
	judged_count = 0
	head_time = start_sec
	end_time = maxf(tail_sec, start_sec)
	head_tier = JudgeTier.NONE
	head_verdict = ""
	head_judged = false
	_mercy = false


func judgement_point_count() -> int:
	return ticks.size() + 1


func is_finished() -> bool:
	return head_judged and judged_count >= ticks.size()


## 主程序派发一次"开头点击"；返回本帧新产生的判定（下标 -1 = 开头点击）
func on_press(press_time: float) -> Array:
	var out: Array = []
	if head_judged:
		return out
	if not TapJudge.in_press_window(head_time - press_time):
		return out                              # 窗口之外：不消费这个判定点
	head_tier = JudgeTier.tap_press_tier((head_time - press_time) * 1000.0)
	head_verdict = JudgeTier.bucket(head_tier)
	head_judged = true
	out.append([-1, head_verdict])
	return out


## 推进到 now：先判断是否需要记一次提前松手宽恕，再补"没按下的开头判定"，
## 最后逐个 tick 评估。返回本帧新产生的判定 [[下标, verdict], ...]，
## 下标 -1 表示开头点击。
func step(now: float, lanes: HoldLaneState) -> Array:
	var out: Array = []
	# 提前松手宽恕：音符已经开始、覆盖范围内没有任何轨道按住、还剩 >50ms 时
	# 记一次，由接下来第一个落定的 tick 消费（原版 _Oz 组循环）。
	if now >= head_time and not lanes.any_held(now) \
			and (end_time - now) * 1000.0 > 50.0:
		_mercy = true
	# 开头点击：窗口走完还没按下 -> Break（只有太晚才自动判）
	if not head_judged and (now - head_time) * 1000.0 > JudgeTier.A_NEAR + 1e-9:
		_set_head(JudgeTier.MISS, out)
	for i in range(ticks.size()):
		if verdicts[i] != "":
			continue
		var dt_ms: float = (float(ticks[i]) - now) * 1000.0
		if dt_ms > JudgeTier.A_EARLY_IGNORE:
			break                     # 后面的 tick 更晚，都还没进 150ms 窗口
		_evaluate(i, dt_ms, now, lanes, out, false)
	return out


## 这一段结束时调用：把还没落定的 tick 收尾
func finish(now: float, lanes: HoldLaneState) -> Array:
	var out: Array = []
	if not head_judged:
		_set_head(JudgeTier.MISS, out)
	for i in range(ticks.size()):
		if verdicts[i] != "":
			continue
		var dt_ms: float = (float(ticks[i]) - now) * 1000.0
		_evaluate(i, dt_ms, now, lanes, out, true)
		if verdicts[i] == "":
			# 兜底：本段直接结束时，按当前吸附到的档位落地
			var tier: int = tiers[i]
			_set_tick(i, tier if tier != JudgeTier.NONE else JudgeTier.MISS, out)
	return out


# ------------------------------------------------------------------ 内部
func _set_head(tier: int, out: Array) -> void:
	head_tier = tier
	head_verdict = JudgeTier.bucket(tier)
	head_judged = true
	out.append([-1, head_verdict])


func _set_tick(index: int, tier: int, out: Array) -> void:
	verdicts[index] = JudgeTier.bucket(tier)
	judged_count += 1
	out.append([index, verdicts[index]])


## 单个 tick 的一次评估（原版 `_pz` PATH_A 的逐槽循环）
func _evaluate(index: int, dt_ms: float, now: float, lanes: HoldLaneState,
		out: Array, force_settle: bool) -> void:
	var current: int = tiers[index]
	var tier := JudgeTier.tap_ladder(lanes.best_error_ms(dt_ms, now))
	var raw := JudgeTier.tap_ladder(dt_ms)
	if JudgeTier.can_write(JudgeTier.MASK_LATE, tier, current):
		current = tier
	elif current == JudgeTier.NONE and raw == JudgeTier.MISS:
		current = JudgeTier.MISS
	tiers[index] = current

	# 这次输入够不够格把判定点吃掉：不够就保持 pending，下一帧用新的误差重评
	var mask: int = JudgeTier.MASK_LATE if dt_ms < 0.0 else JudgeTier.MASK_EARLY
	var hit_combo := JudgeTier.can_write(mask, raw, current)
	if hit_combo and current != JudgeTier.SHINY and current != JudgeTier.MISS:
		if not force_settle:
			return
		# 本段结束：按已吸附到的最优档位落地

	# 提前松手宽恕：把 Exact/Exact+ 降为 Near（不含最后一个 tick，只宽恕一次）
	if _mercy and index < ticks.size() - 1:
		# 原版判定条件：MaskA >> (当前档位 * 7 + NearEarly) —— 即"Near 能不能覆盖当前档位"
		if JudgeTier.can_write(JudgeTier.MASK_LATE, current, JudgeTier.NEAR_EARLY):
			current = JudgeTier.NEAR_EARLY
		_mercy = false
		tiers[index] = current

	if current == JudgeTier.NONE:
		return
	_set_tick(index, current, out)
