# forbidden_note.gd
class_name ForbiddenNote
extends ArcNote

## 禁区：判定规则与空域**完全一致**
## 只是把"保持"
## 状态取反 ——
##  * 空域：鼠标**在区域外** = 离开
##  * 禁区：鼠标**在区域内** = 离开，停在区域外才是保持
## 因此玩家必须"躲开"这条飘带，一直待在里面会按判定点判 Break。
##
## 判定带与空域方向相反：空域向外扩 0.02（更好打），禁区向内缩 0.02
## —— "鼠标位于其中"的判定比禁区画面上的实际大小略小，由 band_margin_sign() 告诉 ArcJudge。
##
## 贴图/配色是空域的红色版本：
##  * 区域外-> 暗红半透明；
##  * 区域内-> 亮红、更不透明；
## 并且放在**禁区图层**：和同位置的空域重叠时
## 两种半透明颜色
## 正常叠加，不会互相闪烁或盖死。


func _ready():
	color_safe = Color(0.8, 0.13, 0.13, FILL_ALPHA)      # 安全
	color_danger = Color(0.8, 0.13, 0.13, FILL_ALPHA)     # 危险
	note_layer = DrawOrder.LAYER_FORBIDDEN      # 压在空域之上
	judge = ForbiddenJudge.new()                   # 专属判定器：规则同空域，"保持"取反
	super._ready()


## 判定带：同样按 0.02 归一化余量，但朝**内**缩 —— 禁区的"鼠标位于其中"
## 判定比画面上的实际大小略小，与空域恰好相反。
func band_margin_sign() -> float:
	return -1.0
