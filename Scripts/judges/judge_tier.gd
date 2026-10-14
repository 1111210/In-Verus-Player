class_name JudgeTier
extends RefCounted

## 判定档位与阶梯 —— 数值与原版 InFalsus 完全一致。
##
## 证据：原版 IL2CPP 代码 `_E._VD._pz`（Tap/Hold，方法 #27926）、`_E._VD._nz`
## （Flick，方法 #27922）与数据侧 `JudgementTypeCount`；完整分析见
## `_extract/out/docs/06_音游判定机制分析.md` §3.3、§5.2、§5.3、§6。
##
## 时间约定：dt = 音符时间 − 输入时间，毫秒，**正数 = 打早了**。

## 阈值比较的浮点容差（毫秒）。1e-6ms = 1ns，远小于任何有意义的判定误差，
## 只用来消掉"秒 → 毫秒"换算带来的 1e-11 量级误差（例如松手 50ms 的 tick
## 本该判 Exact，却因为 50.000000000000014 > 50 掉到 Near）。
const MS_EPS := 1e-6

## 档位枚举 `_K._FH`：与 JudgementTypeCount 的字段顺序一一对应
const NONE := 0
const MISS := 1
const NEAR_EARLY := 2
const NEAR_LATE := 3
const PERFECT_EARLY := 4
const PERFECT_LATE := 5
const SHINY := 6

## 阶梯 A（Tap / Hold）：|dt| ≤ 25 → Shiny、≤ 50 → Perfect、≤ 100 → Near；
## dt < −100 → Miss（只有"太晚"才 Miss）；dt > +150 → 太早，本次输入不消费判定点。
const A_SHINY := 25.0
const A_PERFECT := 50.0
const A_NEAR := 100.0
const A_LATE_IGNORE := -100.0
const A_EARLY_IGNORE := 150.0

## 阶梯 B（Flick）：窗口整体翻倍，50 / 100 / 200，两侧阈值同样是 ±200。
const B_SHINY := 50.0
const B_PERFECT := 100.0
const B_NEAR := 200.0
const B_LATE_IGNORE := -200.0
const B_EARLY_IGNORE := 200.0

## 档位棘轮掩码（原版 `_pz` 0x5F8335 / 0x5F8391、`_nz` 0x5F7AE8）。
## 位下标 = 新档位 * 7 + 当前档位；置位 = 允许写入。
##   MASK_LATE  （dt < 0，已过点）：只允许严格升档；Near 还能把 Miss 救回来；
##   MASK_EARLY （dt ≥ 0，还没到点）：允许持平或升档。
## 于是同一个判定点的档位只会越判越好（"吸附最优"）。
const MASK_LATE := 0x0FCF8F060C080
const MASK_EARLY := 0x1FDF9F1E3C181


## 阶梯 A：Tap / Hold 的档位（含"太早"返回 NONE 的情形）
static func tap_ladder(dt_ms: float) -> int:
	if dt_ms > A_EARLY_IGNORE + MS_EPS:
		return NONE
	var magnitude := absf(dt_ms)
	if magnitude <= A_SHINY + MS_EPS:
		return SHINY
	if magnitude <= A_PERFECT + MS_EPS:
		return PERFECT_EARLY if dt_ms > 0.0 else PERFECT_LATE
	if magnitude <= A_NEAR + MS_EPS:
		return NEAR_EARLY if dt_ms > 0.0 else NEAR_LATE
	if dt_ms < A_LATE_IGNORE - MS_EPS:
		return MISS
	return NONE


## 阶梯 B：Flick 的档位
static func flick_ladder(dt_ms: float) -> int:
	if dt_ms > B_EARLY_IGNORE + MS_EPS:
		return NONE
	var magnitude := absf(dt_ms)
	if magnitude <= B_SHINY + MS_EPS:
		return SHINY
	if magnitude <= B_PERFECT + MS_EPS:
		return PERFECT_EARLY if dt_ms > 0.0 else PERFECT_LATE
	if magnitude <= B_NEAR + MS_EPS:
		return NEAR_EARLY if dt_ms > 0.0 else NEAR_LATE
	if dt_ms < B_LATE_IGNORE - MS_EPS:
		return MISS
	return NONE


## 一次**真实按下**落在轨道上时的档位（原版 `_pz` PATH_B，0x5F85C4–0x5F85E4）：
## 100ms < dt ≤ 150ms 这一段，原版会把档位记成 laneActive ? Miss : None ——
## 也就是"按太早（但还没早到被忽略）会啃掉这个判定点并记 Break"。
## 自动判定（没有按下事件）走 tap_ladder，这一段只会得到 NONE（不做任何事）。
static func tap_press_tier(dt_ms: float) -> int:
	var tier := tap_ladder(dt_ms)
	if tier == NONE and dt_ms > A_NEAR + MS_EPS and dt_ms <= A_EARLY_IGNORE + MS_EPS:
		return MISS
	return tier


## 棘轮：按 mask 判断能不能把 tier 写进当前档位
static func can_write(mask: int, tier: int, current: int) -> bool:
	if tier < 0 or tier > SHINY or current < 0 or current > SHINY:
		return false
	return (mask >> (tier * 7 + current)) & 1 != 0


## 该档位对应的"判定结果"（界面用的四档命名）
static func bucket(tier: int) -> String:
	match tier:
		SHINY:
			return "Exact+"
		PERFECT_EARLY, PERFECT_LATE:
			return "Exact"
		NEAR_EARLY, NEAR_LATE:
			return "Near"
		MISS:
			return "Break"
	return ""


## 档位高低（用于把"更好的一档"挑出来）
static func rank(tier: int) -> int:
	return tier
