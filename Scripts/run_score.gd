class_name RunScore
extends RefCounted

## 单局计分、准度与连击状态。只接收判定结果并维护整数权重，不接触节点、HUD 或飘字。
## 基础分由本局判定点总数均分，Exact+ 额外加一；练习倍率在读取最终分时传入。
## 每个判定点的准度只由判定档位决定：Exact+ 与 Exact 为 1，Near 为 0.5，Break 为 0，
## 实时准度与结算总精准度都不参与练习倍率换算。

const SCORE_UNITS := {"Exact+": 2, "Exact": 2, "Near": 1, "Break": 0}
const ACCURACY_WEIGHTS := {"Exact+": 1.0, "Exact": 1.0, "Near": 0.5, "Break": 0.0}
const TOTAL_SCORE := 100000000.0
const PRACTICE_SCORE_EXPONENT := 0.6

var counts: Dictionary = {"Exact+": 0, "Exact": 0, "Near": 0, "Break": 0}
var score_units: int = 0
var judge_point_count: int = 0
var combo: int = 0
var max_combo: int = 0


## 开局重置全部统计。自动播放的连击固定为本局判定点总数。
func reset(point_count: int, autoplay: bool) -> void:
	judge_point_count = point_count
	counts = {"Exact+": 0, "Exact": 0, "Near": 0, "Break": 0}
	score_units = 0
	combo = point_count if autoplay else 0
	max_combo = combo


## 登记一次判定。未知字符串不改变任何状态并返回 false。
func record(verdict: String, autoplay: bool) -> bool:
	if not counts.has(verdict):
		return false
	counts[verdict] = int(counts[verdict]) + 1
	if autoplay:
		combo = max_combo
	elif verdict == "Break":
		combo = 0
	else:
		combo += 1
		max_combo = maxi(max_combo, combo)
	score_units += int(SCORE_UNITS.get(verdict, 0))
	return true


## 当前分数：基础分按整数权重计算，最终分乘以练习倍率的 0.6 次方。
func score_value(practice_rate: float) -> float:
	var denominator := 2.0 * float(maxi(1, judge_point_count))
	var base := TOTAL_SCORE * float(score_units) / denominator \
		+ float(int(counts.get("Exact+", 0)))
	return base * pow(practice_rate, PRACTICE_SCORE_EXPONENT)


## 已经判定的判定点数。
func judged_count() -> int:
	var total := 0
	for verdict in counts:
		total += int(counts[verdict])
	return total


## 已判定点的准度总和：各档数量乘以该档的单点准度。
func accuracy_points() -> float:
	var total := 0.0
	for verdict in ACCURACY_WEIGHTS:
		total += float(int(counts.get(verdict, 0))) * float(ACCURACY_WEIGHTS[verdict])
	return total


## 实时准度：已判定点的准度总和除以已判定的判定点数；尚未判定时返回 0。
func accuracy() -> float:
	var judged := judged_count()
	if judged <= 0:
		return 0.0
	return accuracy_points() / float(judged)


## 结算总精准度：全部判定点的准度总和除以本局判定点总数；没有判定点时返回 0。
func total_accuracy() -> float:
	if judge_point_count <= 0:
		return 0.0
	return accuracy_points() / float(judge_point_count)


func snapshot() -> Dictionary:
	return {
		"counts": counts.duplicate(),
		"score_units": score_units,
		"judge_point_count": judge_point_count,
		"combo": combo,
		"max_combo": max_combo,
		"accuracy": accuracy(),
		"total_accuracy": total_accuracy(),
	}
