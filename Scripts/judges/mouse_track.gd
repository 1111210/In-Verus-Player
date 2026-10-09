class_name MouseTrack
extends RefCounted

## 帧内鼠标轨迹与"进出某个横向区间"的求解。
##
## 主程序每帧把鼠标位置随帧一起送进来（见 GameMain 的鼠标线段），本类负责把
## **一帧之内**的进入/离开时刻解出来：帧内鼠标 x(t) 与区间左右边界 l(t)/r(t)
## 都按线性处理，交点可以直接解析求解 —— 比"每帧只采一次状态"精确得多，
## 尤其是鼠标在帧中间穿过边界线、或飘带边界扫过静止光标的情况。
##
## 返回的每个时间段都是 [t_start, t_end]（秒），表示这一帧里"位于区间内"的部分；
## 时刻精确到交点，不依赖帧率。

## 一帧内"位于 [l(t), r(t)] 之内"的时间段列表。
## x0/x1 = 帧首/帧末鼠标位置，l0/r0/l1/r1 = 帧首/帧末的区间左右边界。
static func inside_spans(t0: float, x0: float, t1: float, x1: float,
		l0: float, r0: float, l1: float, r1: float) -> Array:
	var spans: Array = []
	var duration := t1 - t0
	if duration <= 0.0:
		return spans

	# 两个"符号函数"（帧内都是线性的），解出它们各自的一个过零点
	var cuts: Array = [t0, t1]
	for coef in [[x0 - l0, (x1 - x0) - (l1 - l0)], [r0 - x0, (r1 - r0) - (x1 - x0)]]:
		var c0 := float(coef[0])
		var dc := float(coef[1])
		if absf(dc) > 1e-12:
			var k := -c0 / dc                  # 归一化位置（0..1）
			if k > 1e-9 and k < 1.0 - 1e-9:
				cuts.append(t0 + duration * k)
	cuts.sort()

	# 逐小段取中点判断内外，相邻的"在内"小段合并
	var start := INF
	for i in range(cuts.size() - 1):
		var a: float = float(cuts[i])
		var b: float = float(cuts[i + 1])
		if b - a < 1e-9:
			continue
		var k := (a + b) * 0.5
		var u := (k - t0) / duration
		var inside := lerpf(x0, x1, u) >= lerpf(l0, l1, u) and lerpf(x0, x1, u) <= lerpf(r0, r1, u)
		if inside and start == INF:
			start = a
		elif not inside and start != INF:
			spans.append([start, a])
			start = INF
	if start != INF:
		spans.append([start, t1])
	return spans
