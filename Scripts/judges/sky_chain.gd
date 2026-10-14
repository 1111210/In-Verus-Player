class_name SkyChain
extends RefCounted

## 空域「连崩」状态机 —— **每个空域/禁区物件各自持有一份**，由**手指位置**驱动。
##
## 常量与状态量与原版 `_E._Ae` / `_VD._oz` 一致（安全时长上限 300ms、离带 2 倍速消耗、
## 断连后 500ms 强制 Miss），但驱动方式不再照搬反编译里的内部标志（`_sfA`/`_SfA`）——
## 那部分反编译可能有误。这里的规则是：
##   * 手指在判定带内   -> 安全时长按 1 倍速回到上限；
##   * 手指离开判定带   -> 按 2 倍速消耗（≈150ms 宽限）；
##   * 安全时长耗尽     -> 断连 + 进入 500ms 强制 Miss 期（期内到期的判定点一律 Break）；
##   * 强制期结束回到带内 -> 重新成活，挂起的判定点恢复 Exact+；
##   * 音符结束时仍未成活 -> 挂起的判定点一次性全部 Break。
## "离开带"的时长按**逐帧采样**的状态时间线积分（每帧采一次光标，不做帧内插值估计）。

## 安全时长上限（原版 `_kEA = 300.0`）
const SAFE_MAX := 0.3
## 强制 Miss 期长度（原版 `_mEA = 500.0`）
const FORCED_MISS := 0.5
## 离带时安全时长的消耗倍率（原版 `_KEA = 2.0`）
const DECAY_RATE := 2.0

var safe_duration: float = SAFE_MAX
var forced_miss_duration: float = 0.0
## 上次推进到的时间
var last_time: float = 0.0
## 本音符是否已经"成活"（进过判定带且连段没断）
var alive: bool = false


## 音符开局复位：安全时长填满、断连标志清零、尚未成活
func reset(start_time: float) -> void:
	safe_duration = SAFE_MAX
	forced_miss_duration = 0.0
	last_time = start_time
	alive = false


func is_forced() -> bool:
	return forced_miss_duration > 0.0


## 当前是否具备成活/恢复的条件（安全时长还有 + 不在强制期）
func can_revive() -> bool:
	return safe_duration > 0.0 and forced_miss_duration <= 0.0


## 推进一小段 dt：在带内回血、离带 2 倍速消耗。
## 消耗到 0 的那一刻会被精确切分出来，这样"断连时刻"不会随调用粒度漂移。
func advance(dt: float, in_band: bool) -> void:
	if dt <= 0.0:
		return
	var previous_forced := forced_miss_duration
	var reduced := clampf(previous_forced - dt, 0.0, FORCED_MISS)
	forced_miss_duration = reduced
	if reduced <= 0.0 and previous_forced > 0.0:
		# 强制 Miss 期刚刚结束：这段时长不计入安全时长，安全时长重置为满
		dt -= previous_forced
		safe_duration = SAFE_MAX
	if in_band and forced_miss_duration <= 0.0:
		if safe_duration > 0.0:
			# 手指在带内 + 连段没断 -> 成活 / 复活。
			# 这一步放在"按时间线积分"里做，所以短于一帧的空域同样能算准：
			# 只要这段窗口里有任何一段时间手指在带内，就当成碰过。
			alive = true
		safe_duration = clampf(safe_duration + dt, 0.0, SAFE_MAX)
		return
	if forced_miss_duration <= 0.0 and safe_duration - DECAY_RATE * dt <= 0.0:
		var to_zero := safe_duration / DECAY_RATE
		if to_zero < dt:
			advance(to_zero, in_band)          # 先精确走到断连那一刻
			advance(dt - to_zero, in_band)     # 剩下的时间处于强制 Miss 期
			return
	safe_duration = clampf(safe_duration - DECAY_RATE * dt, 0.0, SAFE_MAX)
	if safe_duration <= 0.0 and forced_miss_duration <= 0.0:
		alive = false
		forced_miss_duration = FORCED_MISS


## 按"手指进/出判定带"的时间线，把状态机精确推进到 t
func advance_to(t: float, history: StateTimeline) -> void:
	if t <= last_time + 1e-9:
		return
	var cursor := last_time
	var in_band: bool = history.state_at(cursor)
	for cut in history.transition_times_between(last_time, t):
		advance(cut - cursor, in_band)
		cursor = cut
		in_band = history.state_at(cut)
	advance(t - cursor, in_band)
	last_time = t
