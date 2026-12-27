class_name ForbiddenJudge
extends ArcJudge

## 禁区单物件判定数据：几何与 tick 记录和空域相同，只把合规位置取反。
## 空域要求鼠标在判定带内；禁区要求鼠标在判定带外。类别级的脱离时长与罚时由
## 各自独立的 SkyDetachJudge 维护，不与空域共用。
## 判定带比禁区画面上的实际大小略小（空域略大），由 band_margin_sign 区分。


func legal_state(inside: bool) -> bool:
	return not inside


func danger_state(inside: bool) -> bool:
	return inside
