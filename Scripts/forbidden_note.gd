# forbidden_note.gd
class_name ForbiddenNote
extends ArcNote

## 禁区：判定规则与空域相同，但每个物件的合法位置取反。
## 空域要求鼠标在判定带内；禁区要求鼠标在判定带外，停在带内会累计脱离时长并在
## tick 结算时判 Break。禁区与空域各自使用独立的类别级脱离时长，互不共用。
## 判定带比禁区画面上的实际大小略小（空域则略大），由 band_margin_sign 告诉 ArcJudge。
##
## 贴图与配色是空域的红色版本：脱离时长为 0 时为亮红色，随脱离时长逐渐变为
## 暗红色；采用禁区图层，和同位置的空域重叠时两种半透明颜色正常叠加，不会互相
## 闪烁或盖死。


func _ready():
	color_base = Color(0.8, 0.13, 0.13, FILL_ALPHA)
	color_detached = Color(0.42, 0.04, 0.07, FILL_ALPHA)
	note_layer = DrawOrder.LAYER_FORBIDDEN      # 压在空域之上
	judge = ForbiddenJudge.new()
	super._ready()


## 判定带：余量朝内缩，鼠标位于判定带内的判定范围略小于禁区画面。
func band_margin_sign() -> float:
	return -1.0


func uses_forbidden_detach() -> bool:
	return true
